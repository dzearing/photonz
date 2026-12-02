// Watches for a macOS privacy dialog coming up on screen, and records who and
// what was running at that moment. Built and run by
// queue/bin/permission-dialog-watch.sh; see that file for why it exists.
//
// It reads the window list (CGWindowListCopyWindowInfo) every 50 ms. Owner
// names and bounds need no grant; titles do, and are not needed. A window whose
// owner is one of the system's privacy-dialog presenters is a dialog. For each
// one it prints a JSON line: when, which presenter and pid, how big, which
// probe processes were running and since when, how the probe bundle on disk
// was signed at that instant, and which walk and build were running.

import AppKit
import CoreGraphics
import Foundation

let args = CommandLine.arguments
var seconds = 600.0
var bundle = "dist/Photonz Probe.app"
var i = 1
while i < args.count {
    switch args[i] {
    case "--seconds": i += 1; seconds = Double(args[i]) ?? seconds
    case "--bundle": i += 1; bundle = args[i]
    default: break
    }
    i += 1
}

/// Processes that put up the system's privacy and permission dialogs.
let presenters: Set<String> = [
    "universalAccessAuthWarn", "UserNotificationCenter", "SecurityAgent",
    "CoreServicesUIAgent", "tccd", "replayd", "screencaptureui",
    "ScreenCaptureKit", "SystemUIServer", "Privacy & Security",
]

func now() -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    f.timeZone = .current
    return f.string(from: Date())
}

func shell(_ cmd: String) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", cmd]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    do { try p.run() } catch { return "" }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

func emit(_ obj: [String: Any]) {
    if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
       let s = String(data: data, encoding: .utf8) {
        print(s)
        fflush(stdout)
    }
}

/// Everything worth knowing about the probe and the loop at this instant.
func context() -> [String: Any] {
    var c: [String: Any] = [:]
    c["probes"] = NSWorkspace.shared.runningApplications
        .filter { $0.bundleIdentifier == "com.dzearing.photonz.probe" }
        .map { app -> [String: Any] in
            ["pid": Int(app.processIdentifier),
             "launched": app.launchDate.map { ISO8601DateFormatter().string(from: $0) } ?? ""]
        }
    let exe = "\(bundle)/Contents/MacOS/Photonz Probe"
    c["bundleBinaryModified"] = shell("stat -f '%Sm' -t '%Y-%m-%dT%H:%M:%S' '\(exe)' 2>&1")
    c["bundleSignature"] = shell("codesign -dv '\(bundle)' 2>&1 | grep -E 'Authority=|Signature=adhoc|not signed' | head -2 | tr '\\n' ' '")
    c["bundleVerify"] = shell("codesign --verify '\(bundle)' 2>&1 | head -1; echo $?")
    c["walks"] = shell("ps ax -o command | grep -E 'playtest(-all)?\\.sh' | grep -v grep | head -3")
    c["builds"] = shell("ps ax -o command | grep -E 'build-app\\.sh|codesign ' | grep -v grep | head -3")
    return c
}

emit(["event": "start", "t": now(), "seconds": seconds, "bundle": bundle])

var seen: Set<Int> = []
// Windows already up when the watch starts are reported once, marked so.
var first = true
let deadline = Date().addingTimeInterval(seconds)
var dialogs = 0
while Date() < deadline {
    let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
    for w in list {
        guard let owner = w[kCGWindowOwnerName as String] as? String, presenters.contains(owner),
              let id = w[kCGWindowNumber as String] as? Int, !seen.contains(id) else { continue }
        let bounds = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
        let width = bounds["Width"] ?? 0, height = bounds["Height"] ?? 0
        // Menu bar items and 1-point helper windows are not dialogs.
        guard width >= 120, height >= 80 else { continue }
        seen.insert(id)
        if !first { dialogs += 1 }
        var obj = context()
        obj["event"] = first ? "already-up" : "dialog"
        obj["t"] = now()
        obj["owner"] = owner
        obj["ownerPid"] = w[kCGWindowOwnerPID as String] as? Int ?? 0
        obj["window"] = id
        obj["layer"] = w[kCGWindowLayer as String] as? Int ?? 0
        obj["size"] = "\(Int(width))x\(Int(height))"
        emit(obj)
    }
    first = false
    usleep(50_000)
}
emit(["event": "end", "t": now(), "dialogs": dialogs])
