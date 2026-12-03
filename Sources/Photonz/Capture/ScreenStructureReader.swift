import AppKit
import ApplicationServices
import PhotonzCore

/// Reads a live window's own structure at the moment it is captured: the
/// frame, role and words of every element macOS reports in it
/// (`ScreenStructure`), so Rebuild as Pieces can use them beside the pixels.
///
/// What VoiceOver would be told about the window, read the way VoiceOver reads
/// it. This app's own windows need no grant for that; another app's need the
/// Accessibility grant, and without it nothing is read and the capture is
/// taken apart from its pixels alone. Nothing here ever asks for the grant: a
/// capture is not the moment to put up a permission dialog, and the pixels
/// still work.
///
/// Task: take-an-app-s-screen-apart-into-clean-pieces-tha.
@MainActor
enum ScreenStructureReader {

    nonisolated static let maxDepth = 40
    /// How long another app is given to answer, in all.
    nonisolated static let budget: TimeInterval = 1.5

    /// The structure of `window` (frame in the window server's global points,
    /// top-left origin), mapped into a capture of it at `pixelScale`. Nil when
    /// it cannot be read.
    ///
    /// Read through the system's accessibility API off the main thread, which
    /// leaves the main thread free to answer when the window is this app's
    /// own. That needs no grant for this app's own windows (measured
    /// 2026-12-02 on the probe, which holds none: 39 elements of the Settings
    /// window) and the Accessibility grant for anyone else's. Walking this
    /// app's own accessibility objects in process reaches nothing inside a
    /// SwiftUI window (6 elements: the window, its scroll view and the scroll
    /// bar), because SwiftUI builds that tree only for a client asking from
    /// outside.
    static func read(_ window: ScreenWindow, pixelScale: CGFloat) async -> ScreenStructure? {
        let own = NSApp.windows.contains { $0.windowNumber == window.id }
        let pid = own ? ProcessInfo.processInfo.processIdentifier : ownerPID(of: window.id)
        guard let pid, own || AXIsProcessTrusted() else { return nil }
        let frame = window.frame
        let seen = await Task.detached(priority: .userInitiated) {
            Self.walk(pid: pid, frame: frame)
        }.value
        guard !seen.isEmpty else { return nil }
        return ScreenStructure.mapping(seen, app: own ? AppInfo.name : window.ownerName,
                                       window: frame, pixelScale: pixelScale)
    }

    // MARK: The window's elements

    private static func ownerPID(of windowID: Int) -> pid_t? {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(windowID))
                as? [[String: Any]],
              let pid = list.first?[kCGWindowOwnerPID as String] as? Int else { return nil }
        return pid_t(pid)
    }

    nonisolated private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    nonisolated private static func frame(of element: AXUIElement) -> CGRect? {
        guard let position = attribute(element, kAXPositionAttribute),
              let size = attribute(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var point = CGPoint.zero, extent = CGSize.zero
        // Checked to be AXValues just above.
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: point, size: extent)
    }

    nonisolated static func walk(pid: pid_t, frame window: CGRect) -> [ScreenStructure.Seen] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement],
              let match = windows.first(where: { candidate in
                  guard let f = frame(of: candidate) else { return false }
                  return abs(f.minX - window.minX) < 3 && abs(f.minY - window.minY) < 3
                      && abs(f.width - window.width) < 3 && abs(f.height - window.height) < 3
              }) else { return [] }
        let deadline = Date().addingTimeInterval(budget)
        var out: [ScreenStructure.Seen] = []
        func walk(_ element: AXUIElement, depth: Int, clip: CGRect) {
            guard depth < maxDepth, out.count < ScreenStructure.maxElements, Date() < deadline else { return }
            let role = attribute(element, kAXRoleAttribute) as? String ?? "AXUnknown"
            var clip = clip
            if let f = frame(of: element)?.intersection(clip), !f.isNull, f.width > 0, f.height > 0 {
                let said = role == "AXStaticText" || role == "AXHeading"
                    ? [attribute(element, kAXValueAttribute) as? String,
                       attribute(element, kAXTitleAttribute) as? String,
                       attribute(element, kAXDescriptionAttribute) as? String]
                    : [attribute(element, kAXTitleAttribute) as? String,
                       attribute(element, kAXDescriptionAttribute) as? String]
                out.append(ScreenStructure.Seen(role: role, words: said.compactMap { $0 }.first { !$0.isEmpty },
                                                frame: f, depth: depth))
                if role == "AXScrollArea" { clip = f }
            }
            for child in attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                walk(child, depth: depth + 1, clip: clip)
            }
        }
        walk(match, depth: 0, clip: window)
        return out
    }
}
