import CoreGraphics
import Foundation

// move_piece: give a lifted piece one of the named moves in one step
// (`PieceMove.swift`, task `pieces-lifted-from-an-app-move-like-real-things`).
// The keys it writes are the ones set_keys writes, through the same door, so a
// person can pick, drag and ease every one of them afterwards.

/// What a piece's move answers.
public struct PieceMoveAdded: Encodable, Hashable, Sendable {
    public let layer: String
    public let move: String
    public let fromSeconds: Double
    public let toSeconds: Double
    /// The values it keyed.
    public let keyed: [String]
    /// The pointer that clicks it, when the move was started by a click.
    public let pointer: String?
    public let clickSeconds: Double?
}

/// A move_piece call.
public struct AgentMovePiece: Hashable, Sendable {
    public var layer: String
    public var move: PieceMove
    /// Start the move with a pointer click on the piece, on the move's first
    /// moment: on `pointer`, or the video's pointer, or a new one.
    public var click: Bool
    public var pointer: String?

    public init(layer: String, move: PieceMove, click: Bool = false, pointer: String? = nil) {
        self.layer = layer
        self.move = move
        self.click = click
        self.pointer = pointer
    }
}

extension PhotonzDocument {

    /// How a piece sits when nothing moves it: its own box, depth, turn and
    /// opacity, as the inspector shows them.
    public func pieceRest(of layer: Layer) -> PieceRest {
        func number(_ property: MotionProperty, _ otherwise: Double) -> Double {
            if case .number(let value)? = layer.keyStill(property) { return value }
            return otherwise
        }
        return PieceRest(frame: layer.frame.standardized, depth: layer.turn3D?.depth ?? 0,
                         rotation: number(.rotation, 0), opacity: number(.opacity, 100))
    }

    /// Gives a piece a named move: writes its keys and keeps the move on the
    /// layer. Nothing changes where it is refused.
    public mutating func addPieceMove(_ move: PieceMove, to id: UUID) -> Result<PieceMoveAdded, AgentToolError> {
        agentMovePiece(AgentMovePiece(layer: id.uuidString, move: move))
    }

    /// Lands a move_piece call. Nothing changes where it is refused.
    public mutating func agentMovePiece(_ call: AgentMovePiece) -> Result<PieceMoveAdded, AgentToolError> {
        func fail(_ words: String) -> Result<PieceMoveAdded, AgentToolError> {
            .failure(AgentToolError("move_piece: \(words)"))
        }
        guard hasTime else { return fail("a move plays in time, so it goes on a video.") }
        guard let id = UUID(uuidString: call.layer), let layer = layer(id: id) else {
            return fail("there is no layer \(call.layer). read_document lists the layers.")
        }
        guard !layer.isPointer else { return fail("\(layer.name) is the pointer; move a piece it clicks.") }
        let move = call.move
        guard move.lengthMS >= 100 else { return fail("a move lasts at least 0.1 s.") }
        if move.kind == .flyTo, move.to == nil { return fail("fly-to needs to: the x and y its top-left lands on.") }
        let owner = clockOwner(of: layer)
        if let time = owner.time, move.startMS < time.inMS || move.endMS > time.outMS {
            return fail("\(layer.name) is on screen from \(Double(time.inMS) / 1000) to \(Double(time.outMS) / 1000) s, "
                        + "and this move runs \(Double(move.startMS) / 1000) to \(Double(move.endMS) / 1000) s. "
                        + "Lengthen the piece (set_clip) or move it earlier.")
        }
        let rest = pieceRest(of: layer)
        var changed = self
        var keyed: [String] = []
        let tracks = move.tracks(rest: rest, canvas: canvasSize)
        // A glow keyed on a piece with none starts as one showing nothing.
        if tracks.contains(where: { $0.property == .glowOpacity }), layer.style.glowEffects.isEmpty {
            changed.updateLayer(id: id) { $0.style.effects.append(.glow(PieceMove.pressGlow)) }
        }
        for track in tracks {
            let set = AgentSetKeys(layer: call.layer, property: track.property,
                                   keys: track.keys.map { AgentKey(atMS: $0.atMS, value: $0.value, curve: $0.curve) },
                                   pivot: track.hinge.map { .unit($0) })
            if case .failure(let refused) = changed.agentSetKeys(set) {
                return fail(refused.message.replacingOccurrences(of: "set_keys: ", with: ""))
            }
            keyed.append(track.property.rawValue)
        }
        changed.updateLayer(id: id) { edited in
            var moves = (edited.pieceMoves ?? []).filter { !$0.overlaps(move) || $0.kind != move.kind }
            moves.append(move)
            moves.sort { $0.startMS < $1.startMS }
            edited.pieceMoves = moves
        }
        var pointerID: String?
        var clickSeconds: Double?
        if call.click {
            let click = PointerRigClick(atMS: move.startMS, point: move.clickPoint(rest: rest))
            if let named = call.pointer {
                guard let found = UUID(uuidString: named), changed.layer(id: found)?.isPointer == true else {
                    return fail("\(named) is not a pointer. read_document lists the layers.")
                }
                if case .failure(let refused) = changed.addPointerClick(click, to: found) { return fail(refused.message) }
                pointerID = named
            } else if let there = changed.pointerLayers.last {
                if case .failure(let refused) = changed.addPointerClick(click, to: there.id) { return fail(refused.message) }
                pointerID = there.id.uuidString
            } else {
                switch changed.addPointer(clicks: [click]) {
                case .success(let made): pointerID = made.uuidString
                case .failure(let refused): return fail(refused.message)
                }
            }
            clickSeconds = Double(move.startMS) / 1000
        }
        self = changed
        return .success(PieceMoveAdded(layer: call.layer, move: move.kind.rawValue,
                                       fromSeconds: Double(move.startMS) / 1000, toSeconds: Double(move.endMS) / 1000,
                                       keyed: keyed, pointer: pointerID, clickSeconds: clickSeconds))
    }

    /// The move a piece is making at `ms`, if any: what the inspector's Move
    /// row reads.
    public func pieceMove(of id: UUID, atMS ms: Int) -> PieceMove? {
        layer(id: id)?.pieceMoves?.last { ms >= $0.startMS && ms <= $0.endMS }
    }

    /// Takes a move off a piece, with the keys it wrote: every key of its
    /// values inside its stretch. Answers whether there was one.
    @discardableResult
    public mutating func removePieceMove(_ move: PieceMove, from id: UUID) -> Bool {
        guard let layer = layer(id: id), let index = layer.pieceMoves?.firstIndex(of: move) else { return false }
        let rest = pieceRest(of: layer)
        for track in move.tracks(rest: rest, canvas: canvasSize) {
            for key in track.keys {
                _ = agentRemoveKeys(AgentRemoveKeys(layer: id.uuidString, property: track.property, atMS: key.atMS))
            }
        }
        updateLayer(id: id) { edited in
            edited.pieceMoves?.remove(at: index)
            if edited.pieceMoves?.isEmpty == true { edited.pieceMoves = nil }
        }
        return true
    }
}

extension PieceMove {
    /// Whether two moves share any moment.
    func overlaps(_ other: PieceMove) -> Bool { startMS <= other.endMS && other.startMS <= endMS }
}

extension AgentTools {

    static let pieceMoveTools: [AgentTool] = [
        AgentTool(
            name: "move_piece",
            description: "Give a piece on a video one move real things make: deal, drawer, hinge, flip, press (lights as it goes down), extrude, fly-to, spring-open, lift (hold settles it back). Arriving moves end where it sits now, slowing in and never dipping behind its surface. Times may be bars. click: true has the pointer press it as it starts. Ordinary keys. One undo step.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The video's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
                "layer": ["type": "string", "description": "The piece's id from read_document."],
                "move": ["type": "string", "enum": .array(PieceMoveKind.allCases.map { .string($0.rawValue) }),
                         "description": "Which move."],
                "seconds": AgentMusicTime.property("When it starts."),
                "untilSeconds": AgentMusicTime.property("When it ends. Left out, it lasts beats beats of the music."),
                "beats": ["type": "number", "exclusiveMinimum": 0, "maximum": 64,
                          "description": "How long, in beats of the music (at 120 a minute with no music). The move's own when left out: a press 1, a hinge 1.5, a drawer 2."],
                "edge": ["type": "string", "enum": .array(PieceEdge.allCases.map { .string($0.rawValue) }),
                         "description": "hinge, flip, spring-open: the edge it turns about (hinge left, flip and spring-open top when left out). drawer: the side it comes out from (right)."],
                "from": ["type": "object", "description": "deal: where the deck is, the point the piece's middle leaves from. Below the frame when left out.",
                         "properties": ["x": ["type": "number"], "y": ["type": "number"]],
                         "required": ["x", "y"], "additionalProperties": false],
                "to": ["type": "object", "description": "fly-to: where its top-left lands, in canvas points.",
                       "properties": ["x": ["type": "number"], "y": ["type": "number"]],
                       "required": ["x", "y"], "additionalProperties": false],
                "toDepth": ["type": "number", "description": "fly-to: the depth it lands at. Where it is now when left out."],
                "height": ["type": "number", "minimum": 0, "maximum": 2000,
                           "description": "How far, in points: a lift's or a bar's rise (110, 120), a press's travel (12), a fly's arc (380), a deal's (320)."],
                "hold": ["type": "number", "minimum": 0, "description": "lift: seconds it stays up before settling back down. Left out, it stays up."],
                "click": ["type": "boolean", "description": "true: the pointer presses the piece on the move's first moment, with its ring (a new pointer when the video has none)."],
                "pointer": ["type": "string", "description": "With click: which pointer, by id. The video's last pointer when left out."],
            ], required: ["layer", "move"])),
    ]

    static let pieceMoveToolNames: Set<String> = Set(pieceMoveTools.map(\.name))

    static func pieceMoveRequest(_ name: String, _ args: [String: AgentJSON],
                                 document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        guard let layer = args["layer"]?.stringValue else { return fail("say which layer.") }
        guard let word = args["move"]?.stringValue, let kind = PieceMoveKind(rawValue: word) else {
            return fail("say which move: \(PieceMoveKind.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        let seconds = args["seconds"]?.doubleValue ?? 0
        guard seconds >= 0 else { return fail("seconds is 0 or more.") }
        let startMS = Int((seconds * 1000).rounded())
        var lengthMS: Int
        if let until = args["untilSeconds"]?.doubleValue {
            lengthMS = Int((until * 1000).rounded()) - startMS
            guard lengthMS > 0 else { return fail("untilSeconds is after seconds.") }
        } else {
            // A length in beats was turned into untilSeconds where music is
            // under the video (`AgentMusicTime.resolve`); here it is at 120.
            let beats = args["beats"]?.doubleValue ?? kind.standardBeats
            lengthMS = Int((beats * 500).rounded())
        }
        var edge: PieceEdge?
        if let said = args["edge"]?.stringValue {
            guard let named = PieceEdge(rawValue: said) else { return fail("edge is left, right, top or bottom.") }
            edge = named
        }
        func point(_ key: String) -> CGPoint? {
            guard let json = args[key], let x = json["x"]?.doubleValue, let y = json["y"]?.doubleValue else { return nil }
            return CGPoint(x: x, y: y)
        }
        let move = PieceMove(kind: kind, startMS: startMS, lengthMS: lengthMS, edge: edge, from: point("from"),
                             to: point("to"), toDepth: args["toDepth"]?.doubleValue, height: args["height"]?.doubleValue,
                             holdMS: args["hold"]?.doubleValue.map { Int(($0 * 1000).rounded()) })
        return .success(.movePiece(document: document, call: AgentMovePiece(
            layer: layer, move: move, click: args["click"]?.boolValue ?? false, pointer: args["pointer"]?.stringValue)))
    }
}

// MARK: - The inspector's Move row

extension PhotonzDocument {

    /// The Move row's pick: `kind` for the piece at the playhead, or nil to
    /// take off the move there. A move already under the playhead is replaced
    /// in place, keeping its start; a new one starts at the playhead, on the
    /// nearest beat or half beat where there is music, and lasts the kind's
    /// own number of beats. `edge` changes the edge of the move there.
    /// Refused (with the reason) where the piece's time cannot hold it.
    public mutating func pickPieceMove(_ kind: PieceMoveKind?, edge: PieceEdge? = nil, for id: UUID,
                                       atMS playhead: Int, music: MusicGrid?) -> Result<PieceMove?, AgentToolError> {
        let there = pieceMove(of: id, atMS: playhead)
        var changed = self
        if let there { changed.removePieceMove(there, from: id) }
        guard let kind else {
            // None takes the click that started it too.
            if let there { changed.removeClick(startingMove: there, of: id) }
            self = changed
            return .success(nil)
        }
        let start = there?.startMS ?? music?.nearestHalfBeat(toMS: playhead) ?? playhead
        let beats = kind.standardBeats
        let end = music?.ms(afterBeats: beats, from: start) ?? start + Int((beats * 500).rounded())
        var move = PieceMove(kind: kind, startMS: start, lengthMS: max(100, end - start))
        if kind.usesEdge { move.edge = edge ?? (there?.kind == kind ? there?.edge : nil) }
        if kind == .flyTo, let layer = layer(id: id) {
            // Up and over to the right by its own width: a start a person
            // then drags the landing of.
            move.to = CGPoint(x: layer.frame.minX + layer.frame.width, y: layer.frame.minY)
        }
        // A piece whose time ends before the move would is shortened into it.
        if let layer = layer(id: id), let time = clockOwner(of: layer).time, move.endMS > time.outMS {
            move.lengthMS = max(100, time.outMS - move.startMS)
        }
        switch changed.addPieceMove(move, to: id) {
        case .success:
            self = changed
            return .success(move)
        case .failure(let refused):
            return .failure(refused)
        }
    }
}

// MARK: - The Move row's Click switch

extension PhotonzDocument {

    /// How near the move's first moment a pointer's press counts as the one
    /// that starts it: about a frame either side.
    static let pieceMoveClickSlackMS = 40

    /// Where a pointer presses to start `move`: its index on that pointer.
    private func clickStarting(_ move: PieceMove, of id: UUID) -> (pointer: UUID, index: Int)? {
        guard let layer = layer(id: id) else { return nil }
        let box = pieceRest(of: layer).frame.insetBy(dx: -4, dy: -4)
        for pointer in pointerLayers.reversed() {
            guard let clicks = pointer.pointer?.clicks else { continue }
            if let index = clicks.firstIndex(where: {
                abs($0.atMS - move.startMS) <= Self.pieceMoveClickSlackMS && box.contains($0.point)
            }) {
                return (pointer.id, index)
            }
        }
        return nil
    }

    /// The pointer whose press starts the piece's move at `ms`, if one does:
    /// what the Move row's Click switch reads.
    public func pieceMoveClick(of id: UUID, atMS ms: Int) -> UUID? {
        guard let move = pieceMove(of: id, atMS: ms) else { return nil }
        return clickStarting(move, of: id)?.pointer
    }

    /// The Click switch: on, the video's pointer (a new one where there is
    /// none) presses the piece on the first moment of its move at `ms`, with
    /// its ring; off, that press is taken away, and a pointer left with no
    /// clicks goes with it. Answers whether it is on now.
    public mutating func setPieceMoveClick(_ on: Bool, for id: UUID, atMS ms: Int) -> Result<Bool, AgentToolError> {
        guard let move = pieceMove(of: id, atMS: ms), let layer = layer(id: id) else {
            return .failure(AgentToolError("Click starts a move, and this piece has none at the playhead."))
        }
        if !on {
            removeClick(startingMove: move, of: id)
            return .success(false)
        }
        if clickStarting(move, of: id) != nil { return .success(true) }
        let click = PointerRigClick(atMS: move.startMS, point: move.clickPoint(rest: pieceRest(of: layer)))
        if let pointer = pointerLayers.last {
            if case .failure(let refused) = addPointerClick(click, to: pointer.id) { return .failure(refused) }
        } else if case .failure(let refused) = addPointer(clicks: [click]) {
            return .failure(refused)
        }
        return .success(true)
    }

    /// Takes away the press that starts `move`, and the pointer with it when
    /// that was its only click.
    mutating func removeClick(startingMove move: PieceMove, of id: UUID) {
        guard let (pointer, index) = clickStarting(move, of: id),
              let clicks = layer(id: pointer)?.pointer?.clicks else { return }
        if clicks.count == 1 {
            removeLayer(id: pointer)
        } else {
            _ = setPointer(pointer) { $0.clicks.remove(at: index) }
        }
    }
}
