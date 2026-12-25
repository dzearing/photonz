import AppKit
import PhotonzCore

/// The open documents as an agent names them (`docs/design/agent-mcp.md`).
///
/// Each editor gets a short id (`d1`, `d2`, ...) the first time a window is
/// seeded with it, and keeps it for as long as the window is open. Held
/// weakly: a closed window's editor goes away and so does its entry.
@MainActor
enum AgentDocuments {

    private static let editors = NSHashTable<EditorState>.weakObjects()
    private static var count = 0

    static func note(_ editor: EditorState) {
        guard !editor.isWarmUp, editor.agentID == nil else { return }
        count += 1
        editor.agentID = "d\(count)"
        editors.add(editor)
    }

    /// Every editor holding a document in a window, front window first.
    static var open: [EditorState] {
        let order = Dictionary(NSApp.orderedWindows.enumerated().map { (ObjectIdentifier($0.element), $0.offset) },
                               uniquingKeysWith: { first, _ in first })
        return editors.allObjects
            .filter { $0.document != nil && $0.agentID != nil && ($0.hostWindow?.isVisible ?? false) }
            .sorted { a, b in
                let ia = a.hostWindow.flatMap { order[ObjectIdentifier($0)] } ?? Int.max
                let ib = b.hostWindow.flatMap { order[ObjectIdentifier($0)] } ?? Int.max
                return ia < ib
            }
    }

    /// The editor highest in the app's window order: the one a person is
    /// looking at, whether or not it holds the keys right now.
    static var front: EditorState? { open.first }

    /// The session whose call is being carried out, and every call that one
    /// makes in turn. Nil for work from inside the app (Ask, a walk), which
    /// names its document.
    @TaskLocal static var session: AgentSession?

    /// The session at work made or opened this document: from here on its
    /// calls that name none are for this one.
    static func took(_ editor: EditorState) {
        guard let id = editor.agentID else { return }
        session?.document.took(id)
    }

    /// The editor an agent named; when it named none, the one its session made
    /// or opened last, or the one in front if it has done neither.
    static func editor(_ id: String?) -> Result<EditorState, AgentWork.Failure> {
        let open = open
        let working = session?.document ?? AgentSessionDocument()
        switch working.pick(named: id, open: open.compactMap(\.agentID)) {
        case .failure(let refused):
            return .failure(.init(refused.message))
        case .success(let picked):
            guard let editor = open.first(where: { $0.agentID == picked }) else {
                return .failure(.init("There is no document \(picked)."))
            }
            return .success(editor)
        }
    }

    /// The editor seeded from `window` once it holds its document, waited for
    /// up to `patience` seconds; nil if it never came. This is how a tool that
    /// opened a window finds the one IT opened: two agents asking for a new
    /// video at the same moment were each handed the first new window to come
    /// up, whoever's it was (2026-12-06; `Scripts/agent-new-race-drill.mjs`).
    static func editor(seededFrom window: EditorWindowID, patience: Double) async throws -> EditorState? {
        guard let id = window.madeID else { return nil }
        let deadline = Date().addingTimeInterval(patience)
        while Date() < deadline {
            if let made = open.first(where: { $0.seededFrom?.madeID == id && $0.document != nil }) { return made }
            try await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    /// Every file a window's document came from or was saved to.
    static func files(of editor: EditorState) -> [URL] {
        [editor.documentURL, editor.openedFileURL, editor.recordingURL, editor.sourceCaptureURL]
            .compactMap { $0?.standardizedFileURL }
    }
}

/// One agent's connection to the app, for as long as it lasts: what the app
/// remembers about it between calls.
@MainActor
final class AgentSession {
    var document = AgentSessionDocument()
    nonisolated init() {}
}

extension EditorState {
    /// Every layer picked in this window, one or a band's worth: what Ask
    /// works on and what `read_document` says is picked.
    var pickedForAsk: [UUID] {
        Array(multiSelectedLayerIDs.union(selectedLayerID.map { [$0] } ?? []))
    }
}
