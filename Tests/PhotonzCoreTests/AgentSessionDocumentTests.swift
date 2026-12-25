import PhotonzCore
import Testing

/// Which document a call lands in when it names none. Two agents on one app
/// each lost shots into the other's video, because "no document" meant the
/// window in front (the reel-cost eval, 2026-12-07; again on 2026-12-25).
@Suite("An agent call with no document named")
struct AgentSessionDocumentTests {

    /// `open` is front window first, as the app lists it.
    private func pick(_ session: AgentSessionDocument, _ named: String? = nil, open: [String]) -> Result<String, AgentToolError> {
        session.pick(named: named, open: open)
    }

    @Test("goes to the document its session made, whatever is in front")
    func ownDocument() {
        var one = AgentSessionDocument()
        var two = AgentSessionDocument()
        one.took("d1")
        two.took("d2")
        #expect(pick(one, open: ["d2", "d1"]) == .success("d1"))
        #expect(pick(two, open: ["d2", "d1"]) == .success("d2"))
        // The person brings their own window forward.
        #expect(pick(one, open: ["d3", "d2", "d1"]) == .success("d1"))
        #expect(pick(two, open: ["d3", "d2", "d1"]) == .success("d2"))
    }

    @Test("goes to the last one, when the session made or opened several")
    func lastOne() {
        var session = AgentSessionDocument()
        session.took("d1")
        session.took("d4")
        #expect(pick(session, open: ["d1", "d4"]) == .success("d4"))
        session.took("d1")
        #expect(pick(session, open: ["d4", "d1"]) == .success("d1"))
    }

    @Test("goes to the window in front when the session has made or opened nothing")
    func nothingMade() {
        #expect(pick(AgentSessionDocument(), open: ["d2", "d1"]) == .success("d2"))
    }

    @Test("A document named is the one used, and does not change whose the unnamed calls are")
    func named() {
        var session = AgentSessionDocument()
        session.took("d1")
        #expect(pick(session, "d2", open: ["d2", "d1"]) == .success("d2"))
        #expect(pick(session, open: ["d2", "d1"]) == .success("d1"))
    }

    @Test("is refused once its own document is closed, never sent to somebody else's")
    func ownDocumentClosed() throws {
        var session = AgentSessionDocument()
        session.took("d1")
        guard case .failure(let refused) = pick(session, open: ["d3", "d2"]) else {
            Issue.record("landed in a document this session did not make")
            return
        }
        #expect(refused.message.contains("d1"))
        #expect(refused.message.contains("d3, d2"))
        guard case .failure(let none) = pick(session, open: []) else {
            Issue.record("nothing is open")
            return
        }
        #expect(none.message.contains("open_document"))
    }

    @Test("A name that is not open, and nothing open at all, are said plainly")
    func refusals() {
        guard case .failure(let wrong) = pick(AgentSessionDocument(), "d9", open: ["d2", "d1"]),
              case .failure(let noneOpen) = pick(AgentSessionDocument(), "d9", open: []),
              case .failure(let empty) = pick(AgentSessionDocument(), open: []) else {
            Issue.record("expected three refusals")
            return
        }
        #expect(wrong.message == "There is no document d9. The open ones are d2, d1.")
        #expect(noneOpen.message == "There is no document d9, and none is open. Open one with open_document.")
        #expect(empty.message == "No document is open in Photonz. Open one with open_document.")
    }

    @Test("Every tool that takes a document says where a call without one goes")
    func toolsSayIt() {
        for tool in AgentTools.all where tool.name != "make_reel" {
            guard let words = tool.inputSchema["properties"]?["document"]?["description"]?.stringValue else { continue }
            #expect(words.contains(AgentSessionDocument.leftOut), "\(tool.name): \(words)")
        }
    }
}
