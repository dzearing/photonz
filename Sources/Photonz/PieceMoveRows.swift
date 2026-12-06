import PhotonzCore
import SwiftUI

/// **Move**: one of the named moves real things make, for the picked piece at
/// the playhead (`PieceMove.swift`), in the Properties section under Add Key: Deal, Drawer, Hinge, Flip, Press,
/// Extrude, Fly To, Spring Open, Lift. A value of the piece at that moment,
/// like the rows above it: picking one writes its keys on the beat, None takes
/// it off, an Edge row appears for the moves that turn about one, and Click has
/// the pointer press the piece on the move's first moment.
struct PieceMoveRows: View {
    @Environment(EditorState.self) private var editorState

    static let help = "A move this piece makes from the playhead, on the beat"

    var body: some View {
        let there = editorState.pieceMoveAtPlayhead
        VStack(alignment: .leading, spacing: 2) {
            SelectionMenu(label: "Move",
                          // None is a reading of its own, not "nothing to read":
                          // spelt out, or optional chaining folds the two together
                          // and the row says Mixed.
                          reading: StyleReading<PieceMoveKind?>(value: .some(there.map(\.kind)), isMixed: false),
                          options: [nil] + PieceMoveKind.allCases.map(Optional.some),
                          title: { $0?.title ?? "None" },
                          help: Self.help) { kind in
                editorState.pickPieceMove(kind)
            }
            if let there, there.kind.usesEdge {
                SelectionMenu(label: "Edge",
                              reading: StyleReading(value: there.resolvedEdge, isMixed: false),
                              options: PieceEdge.allCases,
                              title: { $0.title },
                              help: there.kind == .drawer ? "The side it comes out from" : "The edge it turns about") { edge in
                    editorState.pickPieceMove(there.kind, edge: edge)
                }
            }
            if there != nil {
                // The pointer presses the piece as its move starts, ring and
                // all: a person's way to have a click drive the move.
                let clicked = editorState.pieceMoveIsClicked
                PanelNamedControl("Click") {
                    Toggle("Click", isOn: Binding(get: { clicked },
                                                  set: { editorState.setPieceMoveClick($0) }))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .labelsHidden()
                        .playtestControl("Move Click", detail: clicked ? "on" : "off")
                }
                .playtestField("Move Click")
                .panelHelp("The pointer clicks it as the move starts")
            }
        }
        .padding(.top, 4)
    }
}
