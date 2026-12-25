/// The document one agent session is working in: the last one it made or
/// opened. A call that names no document goes there.
///
/// It used to go to the window in front, so the moment a person or a second
/// agent brought another window forward, an agent's layers landed in that one
/// and every call still answered as if it had worked (2026-12-07, 2026-12-25).
public struct AgentSessionDocument: Hashable, Sendable {

    /// What every tool's `document` argument says about leaving it out.
    public static let leftOut = "Left out: the one you last made or opened, else the one in front."

    private var last: String?

    public init() {}

    /// The session made or opened this document.
    public mutating func took(_ id: String) { last = id }

    /// The document a call is for, of the `open` ones, front window first.
    ///
    /// A session whose own document has been closed is told so rather than
    /// handed whatever is in front: that window is somebody else's.
    public func pick(named: String?, open: [String]) -> Result<String, AgentToolError> {
        let ids = open.joined(separator: ", ")
        if let named {
            if open.contains(named) { return .success(named) }
            return .failure(AgentToolError(open.isEmpty
                ? "There is no document \(named), and none is open. Open one with open_document."
                : "There is no document \(named). The open ones are \(ids)."))
        }
        guard let front = open.first else {
            return .failure(AgentToolError("No document is open in Photonz. Open one with open_document."))
        }
        guard let last else { return .success(front) }
        if open.contains(last) { return .success(last) }
        return .failure(AgentToolError("\(last), the document you were working in, is no longer open. "
            + "Pass document to say which one this is for. The open ones are \(ids)."))
    }
}
