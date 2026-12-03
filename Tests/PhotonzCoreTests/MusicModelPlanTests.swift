import Foundation
@testable import PhotonzCore
import Testing

/// The music model Photonz scores an edit with is set up and run the way the
/// picture model is (`docs/design/music-model.md`): pinned weights, a private
/// environment built with the `uv` Photonz ships, and a loopback server
/// Photonz starts on first use and lets go when idle. Nobody installs Python,
/// runs a script or keeps anything open.
@Suite("Music: the model Photonz sets up and runs")
struct MusicModelPlanTests {

    let folder = URL(fileURLWithPath: "/Users/someone/Library/Application Support/Photonz/Models")

    @Test("Two sizes are offered, each a pinned download with its sizes")
    func choicesArePinned() throws {
        #expect(MusicModelPlan.choices.map(\.id) == ["stable-audio-3-medium", "stable-audio-3-small-music"])
        for choice in MusicModelPlan.choices {
            #expect(!choice.files.isEmpty)
            #expect(choice.revision.count == 40, "\(choice.id)")
            for file in choice.files {
                #expect(file.bytes > 0, "\(file.name)")
                #expect(file.name.hasPrefix(choice.id + "/"), "\(file.name)")
                #expect(file.url.host() == "huggingface.co")
                #expect(file.url.path().hasPrefix("/\(choice.repo)/resolve/\(choice.revision)/"), "\(file.url)")
                #expect(file.url.path().hasSuffix(String(file.name.dropFirst(choice.id.count + 1))))
            }
            #expect(Set(choice.files.map(\.name)).count == choice.files.count)
            // What the server loads: the diffusion model, its config, and the
            // text encoder with its tokenizer.
            let names = Set(choice.files.map { String($0.name.dropFirst(choice.id.count + 1)) })
            for needed in ["config.json", "model.safetensors", "t5gemma-b-b-ul2/model.safetensors", "t5gemma-b-b-ul2/tokenizer.model"] {
                #expect(names.contains(needed), "\(choice.id) \(needed)")
            }
            // Read-mes and Git's bookkeeping are never downloaded.
            #expect(!names.contains("README.md") && !names.contains(".gitattributes"))
        }
        let medium = try #require(MusicModelPlan.choice(id: "stable-audio-3-medium"))
        // With the stems' 170 MB (`stemsBytes`).
        #expect(AskBuiltInModels.sizeWords(MusicModelPlan.downloadBytes(medium)) == "6.1 GB")
        let small = try #require(MusicModelPlan.choice(id: "stable-audio-3-small-music"))
        #expect(AskBuiltInModels.sizeWords(MusicModelPlan.downloadBytes(small)) == "3.8 GB")
        #expect(MusicModelPlan.choice(id: "musicgen") == nil)
    }

    @Test("The bigger model is offered where it fits, the small one on a smaller Mac, neither below that")
    func offered() throws {
        #expect(MusicModelPlan.offered(memoryGigabytes: 64)?.id == "stable-audio-3-medium")
        #expect(MusicModelPlan.offered(memoryGigabytes: 24)?.id == "stable-audio-3-medium")
        #expect(MusicModelPlan.offered(memoryGigabytes: 16)?.id == "stable-audio-3-small-music")
        #expect(MusicModelPlan.offered(memoryGigabytes: 8) == nil)
        let medium = try #require(MusicModelPlan.choice(id: "stable-audio-3-medium"))
        // Measured 2026-11-28 on an M4 Max: 9.4 to 10.2 GB at its peak.
        #expect(medium.gigabytes >= 10)
    }

    @Test("It is only held beside the picture model where the Mac has room for both")
    func besideThePicture() throws {
        let medium = try #require(MusicModelPlan.choice(id: "stable-audio-3-medium"))
        let small = try #require(MusicModelPlan.choice(id: "stable-audio-3-small-music"))
        #expect(MusicModelPlan.holdsBesidePictures(medium, memoryGigabytes: 64))
        #expect(!MusicModelPlan.holdsBesidePictures(medium, memoryGigabytes: 32))
        #expect(MusicModelPlan.holdsBesidePictures(small, memoryGigabytes: 32))
        #expect(!MusicModelPlan.holdsBesidePictures(small, memoryGigabytes: 16))
    }

    @Test("Its tools are exact versions, with no torch and nothing it never imports")
    func toolsArePinnedAndLean() {
        let names = MusicModelPlan.packages.map { String($0.prefix { $0 != "=" }) }
        for package in MusicModelPlan.packages {
            #expect(package.split(separator: "=").count == 2 && package.contains("=="), "\(package)")
        }
        for needed in ["mlx", "mlx-metal", "mlx-audio", "numpy", "sentencepiece"] {
            #expect(names.contains(needed), "\(needed)")
        }
        for unneeded in ["torch", "torchaudio", "transformers", "librosa", "soundfile", "scipy"] {
            #expect(!names.contains(unneeded), "\(unneeded)")
        }
        #expect(Set(names).count == names.count)
    }

    @Test("Everything it keeps lives in the models folder, apart from the picture model's")
    func layout() throws {
        let medium = try #require(MusicModelPlan.choice(id: "stable-audio-3-medium"))
        let tools = MusicModelPlan.toolsFolder(in: folder)
        #expect(tools.path == folder.path + "/music-tools")
        #expect(tools != AskPictureModelPlan.toolsFolder(in: folder))
        #expect(MusicModelPlan.modelFolder(medium, in: folder).path == folder.path + "/stable-audio-3-medium")
        #expect(MusicModelPlan.python(in: folder).path == tools.path + "/env/bin/python")
        #expect(MusicModelPlan.stampFile(in: folder).path.hasPrefix(tools.path))
    }

    @Test("Setting up the tools is two runs of the uv Photonz ships, kept inside the tools folder")
    func setup() {
        let commands = MusicModelPlan.setupCommands(in: folder)
        let tools = MusicModelPlan.toolsFolder(in: folder).path
        #expect(commands.count == 2)
        #expect(commands[0].prefix(2) == ["venv", "--python"])
        #expect(commands[0].contains(MusicModelPlan.pythonVersion))
        #expect(commands[0].last == tools + "/env")
        #expect(commands[1].prefix(2) == ["pip", "install"])
        #expect(commands[1].contains("--no-deps"))
        #expect(Array(commands[1].suffix(MusicModelPlan.packages.count)) == MusicModelPlan.packages)
        let environment = MusicModelPlan.setupEnvironment(in: folder)
        #expect(environment["UV_PYTHON_INSTALL_DIR"]?.hasPrefix(tools) == true)
        #expect(environment["UV_CACHE_DIR"]?.hasPrefix(tools) == true)
        #expect(environment["UV_PYTHON_PREFERENCE"] == "only-managed")
        #expect(environment["UV_NO_CONFIG"] == "1")
        let stamp = MusicModelPlan.toolsStamp
        #expect(MusicModelPlan.toolsMatch(stamp: stamp))
        #expect(!MusicModelPlan.toolsMatch(stamp: nil))
        #expect(!MusicModelPlan.toolsMatch(stamp: AskPictureModelPlan.toolsStamp))
    }

    @Test("The server runs offline on a port of its own")
    func server() throws {
        for _ in 0..<200 {
            let port = MusicModelPlan.pickPort()
            #expect(MusicModelPlan.ports.contains(port))
            #expect(!AskPictureModelPlan.ports.contains(port))
            #expect(!AskBuiltInServerPlan.ports.contains(port))
            #expect(port != AskRuntime.ollamaPort)
        }
        let medium = try #require(MusicModelPlan.choice(id: "stable-audio-3-medium"))
        let environment = MusicModelPlan.serverEnvironment(medium, in: folder, port: 19_800)
        #expect(environment["PHOTONZ_MUSIC_PORT"] == "19800")
        #expect(environment["PHOTONZ_MUSIC_MODEL"] == MusicModelPlan.modelFolder(medium, in: folder).path)
        #expect(environment["HF_HUB_OFFLINE"] == "1")
        #expect(environment["PYTHONPYCACHEPREFIX"]?.hasPrefix(MusicModelPlan.toolsFolder(in: folder).path) == true)
        #expect(environment["PYTHONNOUSERSITE"] == "1")
        #expect(environment["PYTHONPATH"] == nil)
        let script = URL(fileURLWithPath: "/Applications/Photonz.app/Contents/Resources/MusicModel/server.py")
        #expect(MusicModelPlan.serverArguments(script: script) == ["-I", script.path])
        let base = try #require(MusicModelPlan.base(port: 19_800))
        #expect(base.host() == "127.0.0.1" && base.port == 19_800)
    }

    @Test("Stems come with it: pinned MIT weights and packages, no torch, a stamp of their own")
    func stemsArePinned() {
        let stems = MusicModelPlan.stems
        #expect(stems.revision.count == 40)
        #expect(stems.repo == "ssmall256/demucs-mlx")
        #expect(stems.files.map(\.name) == ["music-stems/htdemucs.safetensors", "music-stems/htdemucs_config.json"])
        for file in stems.files {
            #expect(file.bytes > 0)
            #expect(file.url.host() == "huggingface.co")
            #expect(file.url.path().hasPrefix("/\(stems.repo)/resolve/\(stems.revision)/"))
        }
        #expect(MusicModelPlan.stemsFolder(in: folder).path == folder.path + "/music-stems")
        let names = MusicModelPlan.stemsPackages.map { String($0.prefix { $0 != "=" }) }
        #expect(names.contains("demucs-mlx"))
        for package in MusicModelPlan.stemsPackages { #expect(package.contains("=="), "\(package)") }
        #expect(!names.contains("torch") && !names.contains("demucs"))
        // Added to the same environment, never changing what it already holds,
        // so a build from before stems still finds its tools whole.
        #expect(Set(names).isDisjoint(with: MusicModelPlan.packages.map { String($0.prefix { $0 != "=" }) }))
        #expect(!MusicModelPlan.toolsStamp.contains("demucs"))
        let command = MusicModelPlan.stemsInstallCommand(in: folder)
        #expect(command.prefix(2) == ["pip", "install"])
        #expect(command.contains("--no-deps"))
        #expect(command.contains(MusicModelPlan.python(in: folder).path))
        #expect(Array(command.suffix(MusicModelPlan.stemsPackages.count)) == MusicModelPlan.stemsPackages)
        #expect(MusicModelPlan.stemsStampFile(in: folder).path.hasPrefix(MusicModelPlan.toolsFolder(in: folder).path))
        #expect(MusicModelPlan.stemsStampFile(in: folder) != MusicModelPlan.stampFile(in: folder))
        #expect(MusicModelPlan.stemsMatch(stamp: MusicModelPlan.stemsStamp))
        #expect(!MusicModelPlan.stemsMatch(stamp: nil))
        #expect(!MusicModelPlan.stemsMatch(stamp: MusicModelPlan.toolsStamp))
        // About 170 MB, and part of what a new download says it brings down.
        #expect(MusicModelPlan.stemsBytes > 160_000_000 && MusicModelPlan.stemsBytes < 180_000_000)
    }

    @Test("The server is told where the stems' weights are")
    func serverFindsStems() throws {
        let medium = try #require(MusicModelPlan.choice(id: "stable-audio-3-medium"))
        let environment = MusicModelPlan.serverEnvironment(medium, in: folder, port: 19_800)
        #expect(environment["PHOTONZ_STEMS_MODEL"] == MusicModelPlan.stemsFolder(in: folder).path)
    }

    @Test("Settings credits the model the way its licence asks")
    func attribution() {
        #expect(MusicModelPlan.attribution == "Powered by Stability AI")
        #expect(MusicModelPlan.licenceName == "Stability AI Community License")
        #expect(!MusicModelPlan.blurb.contains("—"))
        #expect(MusicModelPlan.blurb.count <= 40, "\(MusicModelPlan.blurb)")
    }
}

/// What a person (or an agent) asks for, and how long it is when they do not
/// say: the edit's In to Out range when one is marked, the whole edit when not.
@Suite("Music: a request for a track")
struct MusicRequestTests {

    @Test("The length is the In to Out range when marked, the whole edit when not")
    func length() {
        #expect(MusicRequest.length(documentMS: 30_000, inMS: nil, outMS: nil) == 30)
        #expect(MusicRequest.length(documentMS: 30_000, inMS: 4_000, outMS: 19_500) == 15.5)
        // An In without an Out runs to the end; an Out without an In from the start.
        #expect(MusicRequest.length(documentMS: 30_000, inMS: 10_000, outMS: nil) == 20)
        #expect(MusicRequest.length(documentMS: 30_000, inMS: nil, outMS: 12_000) == 12)
        // A range backwards or empty is no range.
        #expect(MusicRequest.length(documentMS: 30_000, inMS: 9_000, outMS: 9_000) == 30)
        #expect(MusicRequest.length(documentMS: 30_000, inMS: 9_000, outMS: 3_000) == 30)
    }

    @Test("A request is tidied into what the model can make")
    func tidied() throws {
        let request = try #require(MusicRequest(prompt: "  calm premium piano  ", seconds: 30, bpm: 120, peak: 20))
        #expect(request.prompt == "calm premium piano")
        #expect(request.takes == MusicRequest.defaultTakes)
        // Nothing to describe is no request.
        #expect(MusicRequest(prompt: "   ", seconds: 30) == nil)
        // Too short to be music, or longer than the model can make.
        #expect(MusicRequest(prompt: "x", seconds: 0.5) == nil)
        #expect(MusicRequest(prompt: "x", seconds: 600)?.seconds == MusicRequest.longestSeconds)
        // A tempo outside what a person would ask for is left to the model.
        #expect(MusicRequest(prompt: "x", seconds: 30, bpm: 20)?.bpm == nil)
        #expect(MusicRequest(prompt: "x", seconds: 30, bpm: 128)?.bpm == 128)
        // A peak off either end has nowhere to land.
        #expect(MusicRequest(prompt: "x", seconds: 30, peak: 29.8)?.peak == nil)
        #expect(MusicRequest(prompt: "x", seconds: 30, peak: -1)?.peak == nil)
        #expect(MusicRequest(prompt: "x", seconds: 30, peak: 12)?.peak == 12)
        #expect(MusicRequest(prompt: "x", seconds: 30, takes: 40)?.takes == MusicRequest.mostTakes)
        #expect(MusicRequest(prompt: "x", seconds: 30, takes: 0)?.takes == 1)
        // The model reads a short description; a long one is cut, never refused.
        let long = String(repeating: "word ", count: 400)
        #expect((MusicRequest(prompt: long, seconds: 30)?.prompt.count ?? 0) <= MusicRequest.longestPrompt)
    }

    @Test("The peak comes from the moment asked for, then the start of the end card")
    func peak() {
        #expect(MusicRequest.peak(askedSeconds: 18, endCardStartMS: 25_000, startMS: 0) == 18)
        #expect(MusicRequest.peak(askedSeconds: nil, endCardStartMS: 25_000, startMS: 0) == 25)
        // Counted from where the music starts, the In mark when there is one.
        #expect(MusicRequest.peak(askedSeconds: nil, endCardStartMS: 25_000, startMS: 5_000) == 20)
        #expect(MusicRequest.peak(askedSeconds: nil, endCardStartMS: nil, startMS: 0) == nil)
    }

    @Test("It goes to the server as the JSON the server reads")
    func wire() throws {
        let request = try #require(MusicRequest(prompt: "tense reveal", seconds: 30, bpm: 120, peak: 20, takes: 3, seed: 9))
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        #expect(object["prompt"] as? String == "tense reveal")
        #expect(object["seconds"] as? Double == 30)
        #expect(object["bpm"] as? Double == 120)
        #expect(object["peak"] as? Double == 20)
        #expect(object["takes"] as? Int == 3)
        #expect(object["seed"] as? Int == 9)
    }

    @Test("Each take the server makes reads back with its measures")
    func takes() throws {
        let json = #"""
        {"takes": [{"path": "/tmp/a.wav", "seed": 9, "told": 31.6, "peak": 20.0, "jump": 3.9,
                    "mixedDb": 1.6, "ends": 29.95, "realEnding": true, "endsWithinBeat": true,
                    "bpm": 120, "beats": [0.25, 0.75, 1.25]}],
         "seconds": 12.4}
        """#
        let made = try JSONDecoder().decode(MusicMade.self, from: Data(json.utf8))
        #expect(made.takes.count == 1)
        let take = try #require(made.takes.first)
        #expect(take.path == "/tmp/a.wav")
        #expect(take.peak == 20 && take.jump == 3.9)
        #expect(take.endsWithinBeat && take.realEnding)
        #expect(take.beats == [0.25, 0.75, 1.25])
        #expect(take.bpm == 120)
        #expect(made.seconds == 12.4)
        #expect(take.stems == nil && take.stemFiles.isEmpty)
    }

    @Test("A take split into stems reads back with each part's file, in lane order")
    func takeWithStems() throws {
        let json = #"""
        {"takes": [{"path": "/tmp/a.wav", "seed": 9, "told": 31.6, "ends": 29.95, "mixedDb": 0,
                    "realEnding": true, "endsWithinBeat": true, "beats": [],
                    "stems": {"chords": "/tmp/a-chords.wav", "drums": "/tmp/a-drums.wav", "bass": "/tmp/a-bass.wav"},
                    "stemsSeconds": 0.4}],
         "seconds": 3}
        """#
        let take = try #require(try JSONDecoder().decode(MusicMade.self, from: Data(json.utf8)).takes.first)
        #expect(take.stemFiles.map(\.part) == [.drums, .bass, .chords])
        #expect(take.stemFiles.first?.path == "/tmp/a-drums.wav")
    }
}
