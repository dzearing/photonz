import Foundation
import PhotonzCore
import Testing

/// A walk that only passes the first time it is ever run on a machine is worse
/// than no walk: it hands back a failure that is not real, and a set of walks
/// with one of those in it stops being worth reading.
///
/// Two ways in were found on 2026-09-04. One walk needed a picture copied into
/// the Screenshots folder first and said so only in prose, so it failed for
/// anyone who had not read the note. Another changed the remembered text size
/// and then went looking for the old size next time round.
///
/// Both are now one line of the walk — a `setup` block the runner performs —
/// and this holds every walk in the folder to it, so neither can come back.
@Suite("Playtest walks say what they need set up")
struct PlaytestWalkSetupTests {

    /// The walk folder, found from this file rather than from the working
    /// directory, which `swift test` does not promise anything about.
    private static var walkDirectory: URL {
        URL(fileURLWithPath: #filePath)          // Tests/PhotonzCoreTests/…
            .deletingLastPathComponent()          // Tests/PhotonzCoreTests
            .deletingLastPathComponent()          // Tests
            .deletingLastPathComponent()          // repo root
            .appendingPathComponent("Scripts/playtest")
    }

    private static func walkFiles() throws -> [URL] {
        let directory = walkDirectory
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default
            .contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// A `seed` note says what a walk IS, for whoever reads it. The moment it
    /// starts saying what to DO first, it is setup, and only a person can carry
    /// it out. These are the words a walk's prose uses when that has happened.
    private static let instructionMarkers = [
        "before running", "before you run", "beforehand", "first run",
        "cp \"", "cp ", "mkdir", "~/",
    ]

    @Test("No walk hides setup in a note only a person can carry out")
    func setupIsNeverLeftInProse() throws {
        let files = try Self.walkFiles()
        try #require(!files.isEmpty, "no walks found in \(Self.walkDirectory.path)")

        for file in files {
            let top = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
            guard let seed = top?["seed"] as? String else { continue }
            let lowered = seed.lowercased()
            let found = Self.instructionMarkers.filter { lowered.contains($0) }
            #expect(found.isEmpty, """
                \(file.lastPathComponent) tells the reader to do something first \
                ("\(found.joined(separator: "\", \""))"), which nothing enforces, so \
                the walk fails for anyone who did not read the note. Say it in the \
                walk's "setup" block instead — "forget" for a remembered setting, \
                "captures" for a picture the Library shelf needs — and the runner \
                does it, and undoes it, every time.
                """)
        }
    }

    /// A walk naming a fixture that is not there would fail at run time with a
    /// puzzle rather than an answer, and the failure would only show on the
    /// machine that ran it.
    @Test("Every picture a walk borrows for the capture folder exists")
    func lentCapturesExist() throws {
        for file in try Self.walkFiles() {
            let script = try PlaytestScript.decode(try Data(contentsOf: file))
            for capture in script.setup.captures {
                // One name is not a file: it means the guides' sample
                // recording, written fresh by the runner.
                if capture == PlaytestSetup.sampleRecordingToken { continue }
                let url = capture.hasPrefix("/")
                    ? URL(fileURLWithPath: capture)
                    : file.deletingLastPathComponent().appendingPathComponent(capture).standardizedFileURL
                #expect(FileManager.default.fileExists(atPath: url.path), """
                    \(file.lastPathComponent) borrows the capture "\(capture)", and there \
                    is no such file at \(url.path).
                    """)
            }
        }
    }

    /// Same again for the walk's own working copies, and for the other half of
    /// it: a step that names "scratch/..." in a walk that never asked for a
    /// folder would fail at run time on a machine nobody is watching.
    @Test("Every file a walk works on a copy of exists, and nothing names a folder it never asked for")
    func scratchFilesExistAndAreAskedFor() throws {
        for file in try Self.walkFiles() {
            let script = try PlaytestScript.decode(try Data(contentsOf: file))
            var copies: Set<String> = []
            for scratch in script.setup.scratch {
                // The two samples are written on demand rather than kept in the
                // repo, so there is no file to look for: what is checked is
                // that the walk names its copy by the name it will land under.
                if let sample = PlaytestSampleFile.copy(scratch) {
                    copies.insert(sample.fileName)
                    continue
                }
                let url = scratch.hasPrefix("/")
                    ? URL(fileURLWithPath: scratch)
                    : file.deletingLastPathComponent().appendingPathComponent(scratch).standardizedFileURL
                #expect(FileManager.default.fileExists(atPath: url.path), """
                    \(file.lastPathComponent) works on a copy of "\(scratch)", and there \
                    is no such file at \(url.path).
                    """)
                copies.insert(url.lastPathComponent)
            }
            let text = try String(decoding: Data(contentsOf: file), as: UTF8.self)
            for named in Self.scratchPaths(in: text) {
                #expect(copies.contains(named), """
                    \(file.lastPathComponent) names "scratch/\(named)", and its setup block never \
                    asked for a copy of it. Add the file to "scratch" in setup, or the walk fails \
                    the moment it runs anywhere.
                    """)
            }
        }
    }

    /// The names a walk uses after `scratch/`, read out of the text so a step
    /// that takes a file in some future shape is covered without being listed.
    private static func scratchPaths(in text: String) -> [String] {
        text.components(separatedBy: "\"scratch/").dropFirst().compactMap { rest in
            rest.firstIndex(of: "\"").map { String(rest[rest.startIndex..<$0]) }
        }
    }

    /// Menus that are a list of ACTIONS rather than a value: the plus on the
    /// Effects header is a button that always says "+", so what you pick from
    /// it is a thing to do and never a word some menu is now wearing. Picking
    /// Shadow from it and then opening the Shadow row's own menu is the normal
    /// flow, not the mistake the rule below is about.
    private static let actionMenus: Set<String> = ["Add Effect"]

    /// A menu in the dock wears its own value, so a walk that names one by the
    /// words on it is naming something that changes the moment the walk uses
    /// it. The row it sits on holds still; that is its name.
    @Test("No walk names a menu by a value that walk is about to change")
    func menusAreNamedByTheirRowNotTheirValue() throws {
        for file in try Self.walkFiles() {
            let script = try PlaytestScript.decode(try Data(contentsOf: file))
            var opened: [String] = []
            for step in script.steps {
                guard case .panelMenu(let menu, _, _, let choose, _, _) = step else { continue }
                guard !Self.actionMenus.contains(menu) else { continue }
                #expect(!opened.contains(menu), """
                    \(file.lastPathComponent) opens a menu called "\(menu)" after an \
                    earlier step already chose that value from one, so the second run \
                    of this walk finds a menu saying something else. Name the menu by \
                    the row it sits on ("Size", "Vertical") rather than by the words \
                    it happens to be showing.
                    """)
                if let choose { opened.append(choose) }
            }
        }
    }

    /// The other half of the same promise, and the one 252 of the 497 walks in
    /// this folder were quietly missing on 2026-09-16: a walk that names
    /// nothing in `forget` starts from whatever the last thing to use this
    /// machine happened to leave behind.
    ///
    /// Measured on that date, the probe's own settings held a remembered text
    /// face of Georgia, a tutorial stopped six steps in, three layer groups
    /// left open on a fixture, and a dock section order one migration out of
    /// date. Every walk that did not say `forget` inherited all four, so it was
    /// passing or failing on the history of the machine rather than on the app,
    /// and two walks were reported as disagreeing with themselves about one run
    /// in thirty.
    ///
    /// So the line is not optional. `"forget": ["all"]` is the whole of it for
    /// a walk with no opinion, and a walk that names areas is saying it wants
    /// the rest inherited on purpose.
    @Test("Every walk says what it wants forgotten")
    func everyWalkNamesWhatItForgets() throws {
        let files = try Self.walkFiles()
        try #require(!files.isEmpty, "no walks found in \(Self.walkDirectory.path)")

        var silent: [String] = []
        for file in files {
            let script = try PlaytestScript.decode(try Data(contentsOf: file))
            if script.setup.forget.isEmpty { silent.append(file.lastPathComponent) }
        }
        #expect(silent.isEmpty, """
            \(silent.count) walk(s) never say what they want forgotten, so each one starts \
            from whatever the last run on the machine left behind and means something \
            different on every machine: \(silent.prefix(12).joined(separator: ", "))\
            \(silent.count > 12 ? ", and \(silent.count - 12) more" : ""). Give each a \
            setup block with "forget": ["all"], or name the areas it wants cleared.
            """)
    }
}

/// A walk about the tracks starts with them showing, the way a person who
/// last left a recording's timeline open finds it; a walk about opening a
/// recording to watch says nothing and gets the tucked-away default.
@Suite("A walk says how the timeline was last left")
struct PlaytestTimelineSetupTests {

    @Test("it reads open or put away")
    func reads() throws {
        let open = try PlaytestScript.decode(Data("""
        { "setup": { "forget": ["all"], "timelineOpen": true }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(open.setup.timelineOpen == true)
        #expect(open.setup.isEmpty == false)
        let away = try PlaytestScript.decode(Data("""
        { "setup": { "timelineOpen": false }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(away.setup.timelineOpen == false)
    }

    /// Walks click at window points measured with a recording at Fit, so a
    /// recording opens at Fit in a walk unless it asks for the room after the
    /// end that a person's recording opens with (`TimelineZoom.opening`).
    @Test("it can ask for the room after the end a recording opens with")
    func room() throws {
        let roomy = try PlaytestScript.decode(Data("""
        { "setup": { "timelineRoom": true }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(roomy.setup.timelineRoom)
        #expect(roomy.setup.isEmpty == false)
        let plain = try PlaytestScript.decode(Data("""
        { "setup": { "forget": ["all"] }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(!plain.setup.timelineRoom)
    }

    /// The editor window comes back at the frame the last one was left at. A
    /// walk can start from a screen-wide one, which is what a walk that sizes
    /// its window differently has to cope with (2026-11-19: SwiftUI chased the
    /// old size up to 100000 points and AppKit crashed the probe).
    @Test("it can start from a screen-wide editor window left by the last one")
    func screenWideWindow() throws {
        let wide = try PlaytestScript.decode(Data("""
        { "setup": { "screenWideWindow": true }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(wide.setup.screenWideWindow)
        #expect(wide.setup.isEmpty == false)
        let plain = try PlaytestScript.decode(Data("""
        { "setup": { "forget": ["all"] }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(!plain.setup.screenWideWindow)
    }

    @Test("saying nothing leaves it to the app")
    func unsaid() throws {
        let script = try PlaytestScript.decode(Data("""
        { "setup": { "forget": ["all"] }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(script.setup.timelineOpen == nil)
    }

    @Test("it is a yes or a no")
    func onlyABool() {
        #expect(throws: PlaytestScriptError.self) {
            try PlaytestScript.decode(Data("""
            { "setup": { "timelineOpen": "yes" }, "steps": [ { "do": "wait", "seconds": 0 } ] }
            """.utf8))
        }
    }
}

/// A walk that needs the probe to be the active app for the whole run (a live
/// menu bar, a press SwiftUI only takes in the app in front) says so, and waits
/// for the Mac to itself like a walk that photographs an open menu.
@Suite("A walk says it needs the probe in front")
struct PlaytestFrontSetupTests {

    @Test("it reads a yes")
    func reads() throws {
        let script = try PlaytestScript.decode(Data("""
        { "setup": { "forget": ["all"], "front": true }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(script.setup.front == true)
        #expect(PlaytestSetup(front: true).isEmpty == false)
    }

    @Test("saying nothing leaves the probe in the back")
    func unsaid() throws {
        let script = try PlaytestScript.decode(Data("""
        { "setup": { "forget": ["all"] }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(script.setup.front == false)
    }

    @Test("it is a yes or a no")
    func onlyABool() {
        #expect(throws: PlaytestScriptError.self) {
            try PlaytestScript.decode(Data("""
            { "setup": { "front": "please" }, "steps": [ { "do": "wait", "seconds": 0 } ] }
            """.utf8))
        }
    }
}

/// Every picture a walk takes shows the window in its in-front look, accent
/// colours and all, though the probe stays behind the person's work. A walk
/// about the background look itself says so and keeps it.
@Suite("A walk can photograph the window's background look on purpose")
struct PlaytestBehindLookSetupTests {

    @Test("it reads a yes")
    func reads() throws {
        let script = try PlaytestScript.decode(Data("""
        { "setup": { "behindLook": true }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(script.setup.behindLook == true)
        #expect(PlaytestSetup(behindLook: true).isEmpty == false)
    }

    @Test("saying nothing photographs the in-front look")
    func unsaid() throws {
        let script = try PlaytestScript.decode(Data("""
        { "setup": { "forget": ["all"] }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(script.setup.behindLook == false)
        #expect(PlaytestSetup().isEmpty)
    }

    @Test("it is a yes or a no")
    func onlyABool() {
        #expect(throws: PlaytestScriptError.self) {
            try PlaytestScript.decode(Data("""
            { "setup": { "behindLook": "grey" }, "steps": [ { "do": "wait", "seconds": 0 } ] }
            """.utf8))
        }
    }

    @Test("the walks about the background look say so")
    func behindWalksSaySo() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Scripts/playtest").standardized
        for name in ["blue-confirm-buttons-read-behind-walk", "edit-original-done-reads-behind-walk"] {
            let script = try PlaytestScript.decode(Data(contentsOf: folder.appendingPathComponent("\(name).json")))
            #expect(script.setup.behindLook, "\(name) photographs the background look and must say behindLook")
        }
    }
}

/// A walk that times the app while a video plays keeps the editor's window
/// SHOWN for the whole walk, behind the person's own windows, so what it
/// measures is what a window on screen costs rather than one at zero alpha
/// (`playing-a-five-minute-captioned-recording-never`).
@Suite("A walk can keep the editor's window shown")
struct PlaytestShownSetupTests {

    @Test("it reads a yes")
    func reads() throws {
        let script = try PlaytestScript.decode(Data("""
        { "setup": { "shown": true }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(script.setup.shown == true)
        #expect(PlaytestSetup(shown: true).isEmpty == false)
    }

    @Test("saying nothing keeps the window invisible, as every walk always has")
    func unsaid() throws {
        let script = try PlaytestScript.decode(Data("""
        { "setup": { "forget": ["all"] }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(script.setup.shown == false)
        #expect(PlaytestSetup().isEmpty)
    }

    @Test("it is a yes or a no")
    func onlyABool() {
        #expect(throws: PlaytestScriptError.self) {
            try PlaytestScript.decode(Data("""
            { "setup": { "shown": "yes please" }, "steps": [ { "do": "wait", "seconds": 0 } ] }
            """.utf8))
        }
    }

    @Test("the walk timing playback of the long captioned talk keeps its window shown, with no switch changed")
    func playbackWalkSaysSo() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Scripts/playtest").standardized
        let script = try PlaytestScript.decode(Data(contentsOf: folder.appendingPathComponent(
            "a-long-captioned-recording-plays-walk.json")))
        #expect(script.setup.shown)
        #expect(script.setup.flags.isEmpty)
    }
}

/// A stopwatch walk times what a person gets: the probe's walk markers, about
/// half the window's views, come down for the length of each timed click and
/// go back up before the walk looks for anything again.
@Suite("A walk times its clicks without its own markers")
struct PlaytestTimedWithoutMarkersSetupTests {

    @Test("it reads a yes")
    func reads() throws {
        let script = try PlaytestScript.decode(Data("""
        { "setup": { "timedWithoutMarkers": true }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(script.setup.timedWithoutMarkers == true)
        #expect(PlaytestSetup(timedWithoutMarkers: true).isEmpty == false)
    }

    @Test("saying nothing keeps the markers up")
    func unsaid() throws {
        let script = try PlaytestScript.decode(Data("""
        { "setup": { "forget": ["all"] }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(script.setup.timedWithoutMarkers == false)
    }

    @Test("it is a yes or a no")
    func onlyABool() {
        #expect(throws: PlaytestScriptError.self) {
            try PlaytestScript.decode(Data("""
            { "setup": { "timedWithoutMarkers": 1 }, "steps": [ { "do": "wait", "seconds": 0 } ] }
            """.utf8))
        }
    }
}

/// A walk about how history copes with a big folder asks for one of its own:
/// `"history": 500` swaps the person's Screenshots folder for a generated one
/// of 500 captures, so its numbers do not depend on whose Mac it ran on.
@Suite("A walk asks for a generated history")
struct PlaytestHistorySetupTests {

    @Test("it reads a count")
    func readsACount() throws {
        let script = try PlaytestScript.decode(Data("""
        { "setup": { "history": 500 }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(script.setup.history == 500)
        #expect(script.setup.isEmpty == false)
    }

    @Test("saying nothing keeps the person's own folder")
    func unsaid() throws {
        let script = try PlaytestScript.decode(Data("""
        { "setup": { "forget": ["all"] }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(script.setup.history == nil)
    }

    @Test("it is a whole number of captures, at least one")
    func onlyACount() {
        for bad in ["\"lots\"", "0", "-3", "2.5", "true"] {
            #expect(throws: PlaytestScriptError.self) {
                try PlaytestScript.decode(Data("""
                { "setup": { "history": \(bad) }, "steps": [ { "do": "wait", "seconds": 0 } ] }
                """.utf8))
            }
        }
    }

    @Test("one in three of them is a recording")
    func aThirdAreRecordings() {
        let kinds = PlaytestSetup.generatedHistoryKinds(count: 9)
        #expect(kinds.count == 9)
        #expect(kinds.filter { $0 == .video }.count == 3)
        #expect(PlaytestSetup.generatedHistoryKinds(count: 500).filter { $0 == .video }.count == 166)
    }
}

/// A walk about Ask on a Mac that has never downloaded its model says so, and
/// the probe looks for models in an empty folder of the walk's own, whatever
/// the machine running it has downloaded.
@Suite("A walk can start with no model for Ask")
struct PlaytestAskModelSetupTests {

    @Test("it reads yes, and saying nothing means the Mac's own models")
    func reads() throws {
        let missing = try PlaytestScript.decode(Data("""
        { "setup": { "askModelMissing": true }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(missing.setup.askModelMissing)
        #expect(missing.setup.isEmpty == false)
        let unsaid = try PlaytestScript.decode(Data("""
        { "setup": { "forget": ["all"] }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(unsaid.setup.askModelMissing == false)
    }

    @Test("it is a yes or a no")
    func onlyBooleans() {
        #expect(throws: PlaytestScriptError.self) {
            try PlaytestScript.decode(Data("""
            { "setup": { "askModelMissing": "yes" }, "steps": [ { "do": "wait", "seconds": 0 } ] }
            """.utf8))
        }
    }
    @Test("it can name the only models the Mac has, by their ids, and an unknown id is refused")
    func onlySome() throws {
        let some = try PlaytestScript.decode(Data("""
        { "setup": { "askModelsOnly": ["qwen3.6-35b-a3b"] }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(some.setup.askModelsOnly == ["qwen3.6-35b-a3b"])
        #expect(some.setup.isEmpty == false)
        let unsaid = try PlaytestScript.decode(Data("""
        { "setup": { "forget": ["all"] }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(unsaid.setup.askModelsOnly == nil)
        #expect(throws: PlaytestScriptError.self) {
            try PlaytestScript.decode(Data("""
            { "setup": { "askModelsOnly": ["no-such-model"] }, "steps": [ { "do": "wait", "seconds": 0 } ] }
            """.utf8))
        }
        #expect(throws: PlaytestScriptError.self) {
            try PlaytestScript.decode(Data("""
            { "setup": { "askModelsOnly": ["qwen3.6-35b-a3b"], "askModelMissing": true }, "steps": [ { "do": "wait", "seconds": 0 } ] }
            """.utf8))
        }
    }
}

/// A walk can take the probe off the network for the rest of its life: it
/// proves Ask runs with everything already on the Mac, the person's own
/// Wi-Fi untouched.
@Suite("A walk can run the probe with no network")
struct PlaytestOfflineSetupTests {

    @Test("it reads yes, and saying nothing leaves the network alone")
    func reads() throws {
        let offline = try PlaytestScript.decode(Data("""
        { "setup": { "offline": true }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(offline.setup.offline)
        #expect(offline.setup.isEmpty == false)
        let unsaid = try PlaytestScript.decode(Data("""
        { "setup": { "forget": ["all"] }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(unsaid.setup.offline == false)
        #expect(throws: PlaytestScriptError.self) {
            try PlaytestScript.decode(Data("""
            { "setup": { "offline": "yes" }, "steps": [ { "do": "wait", "seconds": 0 } ] }
            """.utf8))
        }
    }

    @Test("the block lets the Mac's own loopback through and nothing else")
    func profile() {
        let profile = PlaytestOffline.profile
        #expect(profile.contains("(deny network-outbound (remote ip))"))
        #expect(profile.contains("(allow network-outbound (remote ip \"localhost:*\"))"))
        #expect(profile.hasPrefix("(version 1)"))
    }
}

/// A walk that presses Install in Settings > Agents gives the probe a home
/// folder of its own to install into, so the person's Claude Code and Copilot
/// are never touched by a walk.
@Suite("A walk can give Settings > Agents a home of its own")
struct PlaytestAgentHomeSetupTests {

    @Test("it reads yes, and saying nothing installs into the real home")
    func reads() throws {
        let own = try PlaytestScript.decode(Data("""
        { "setup": { "agentHome": true }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(own.setup.agentHome)
        #expect(own.setup.isEmpty == false)
        let unsaid = try PlaytestScript.decode(Data("""
        { "setup": { "forget": ["all"] }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(unsaid.setup.agentHome == false)
        #expect(throws: PlaytestScriptError.self) {
            try PlaytestScript.decode(Data("""
            { "setup": { "agentHome": 1 }, "steps": [ { "do": "wait", "seconds": 0 } ] }
            """.utf8))
        }
    }
}

struct PlaytestMusicToolsMissingSetupTests {

    @Test("it reads yes, and saying nothing uses the Mac's own music model as it is")
    func reads() throws {
        let own = try PlaytestScript.decode(Data("""
        { "setup": { "musicToolsMissing": true }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(own.setup.musicToolsMissing)
        #expect(own.setup.isEmpty == false)
        let unsaid = try PlaytestScript.decode(Data("""
        { "setup": { "forget": ["all"] }, "steps": [ { "do": "wait", "seconds": 0 } ] }
        """.utf8))
        #expect(unsaid.setup.musicToolsMissing == false)
        #expect(throws: PlaytestScriptError.self) {
            try PlaytestScript.decode(Data("""
            { "setup": { "musicToolsMissing": "yes" }, "steps": [ { "do": "wait", "seconds": 0 } ] }
            """.utf8))
        }
    }
}
