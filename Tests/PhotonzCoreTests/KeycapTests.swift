import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Shortcuts pressed while recording, shown as keycaps (`Keycaps.swift`).
@Suite("Keycaps from the recording")
struct KeycapTests {

    // MARK: - What is kept

    @Test func aShortcutIsKeptWithItsModifiersInTheMacsOrder() {
        #expect(Keystroke.caps(keyCode: 40, characters: "k", command: true, shift: true,
                               option: false, control: false) == ["⇧", "⌘", "K"])
        #expect(Keystroke.caps(keyCode: 0, characters: "a", command: false, shift: false,
                               option: true, control: true) == ["⌃", "⌥", "A"])
        #expect(Keystroke.caps(keyCode: 49, characters: " ", command: true, shift: false,
                               option: false, control: false) == ["⌘", "Space"])
    }

    @Test func namedKeysAreKeptOnTheirOwn() {
        #expect(Keystroke.caps(keyCode: 36, characters: "\r", command: false, shift: false,
                               option: false, control: false) == ["↩"])
        #expect(Keystroke.caps(keyCode: 53, characters: nil, command: false, shift: false,
                               option: false, control: false) == ["esc"])
        #expect(Keystroke.caps(keyCode: 126, characters: nil, command: false, shift: true,
                               option: false, control: false) == ["⇧", "↑"])
    }

    @Test func typedTextIsNeverKept() {
        // Letters, numbers and symbols, alone, with Shift, or with Option
        // (accented letters), and the space bar on its own.
        for (code, chars, shift, option) in [(UInt16(0), "a", false, false), (UInt16(0), "A", true, false),
                                             (UInt16(18), "1", false, false), (UInt16(14), "é", false, true),
                                             (UInt16(49), " ", false, false), (UInt16(43), ",", false, false)] {
            #expect(Keystroke.caps(keyCode: code, characters: chars, command: false, shift: shift,
                                   option: option, control: false) == nil, "\(chars)")
        }
        // A modifier pressed alone has no character and is not a shortcut.
        #expect(Keystroke.caps(keyCode: 55, characters: "", command: true, shift: false,
                               option: false, control: false) == nil)
    }

    @Test func theRecordCountsShortcutsFromTheFirstFrameAndReadsBackOldFiles() throws {
        let space = PointerSpace(displayFrame: CGRect(x: 0, y: 0, width: 100, height: 100),
                                 sourceRect: CGRect(x: 0, y: 0, width: 100, height: 100),
                                 pixelSize: CGSize(width: 200, height: 200))
        var take = PointerTrackRecording(space: space)
        take.key(["⌘", "K"], atHostSeconds: 9.5)
        take.key(["⌘", "Z"], atHostSeconds: 11.25)
        let track = take.finished(firstFrameHostSeconds: 10)
        #expect(track.keystrokes.map(\.downMS) == [1250])
        #expect(track.keystrokes.first?.keys == ["⌘", "Z"])
        let read = try JSONDecoder().decode(PointerTrack.self, from: JSONEncoder().encode(track))
        #expect(read.keystrokes.map(\.keys) == [["⌘", "Z"]])
        // A record from before shortcuts reads back with none, and one with
        // none is written without the key.
        let old = #"{"version":1,"width":200,"height":200,"samples":[],"clicks":[]}"#
        #expect(try JSONDecoder().decode(PointerTrack.self, from: Data(old.utf8)).keystrokes.isEmpty)
        let plain = PointerTrack(pixelSize: CGSize(width: 2, height: 2), samples: [], clicks: [])
        #expect(!String(decoding: try JSONEncoder().encode(plain), as: UTF8.self).contains("keystrokes"))
    }

    // MARK: - On the clip

    static func document(_ strokes: [RecordedKeystroke],
                         place: KeycapPlace = .auto, clicks: [PointerClick] = []) -> (PhotonzDocument, UUID) {
        var layer = CalloutTests.clip()
        if !clicks.isEmpty {
            layer.clickEffect = ClickEffect(isOn: false)
            layer.clickEffect?.recorded = clicks
        }
        var document = PhotonzDocument(canvasSize: CGSize(width: 1000, height: 500), layers: [layer])
        document.durationMS = 12_000
        document.setKeycaps(onClip: layer.id, recorded: strokes) {
            $0.isOn = true
            $0.place = place
        }
        return (document, layer.id)
    }

    static let save = RecordedKeystroke(downMS: 2000, keys: ["⌘", "S"])
    static let undo = RecordedKeystroke(downMS: 2600, keys: ["⌘", "Z"])

    static func caps(_ document: PhotonzDocument, at ms: Int, clip: UUID) -> [Layer] {
        document.drawn(atTimeMS: ms).layers.filter { $0.id != clip }
    }

    @Test func eachShortcutIsDrawnAsKeysWithTheirMarks() throws {
        let (document, clip) = Self.document([Self.save])
        #expect(Self.caps(document, at: 1900, clip: clip).isEmpty)
        let up = Self.caps(document, at: 2500, clip: clip)
        // Two keys, each a plate and its mark.
        #expect(up.count == 4)
        let marks = up.compactMap { layer -> String? in
            if case .text(let t) = layer.content { return t.string }
            return nil
        }
        #expect(marks == ["⌘", "S"])
        // Along the bottom of the clip, side by side, centred.
        let plates = up.filter { if case .annotation = $0.content { return true } else { return false } }
        #expect(plates.allSatisfy { $0.frame.minY > 350 })
        let row = plates.map(\.frame).reduce(CGRect.null) { $0.union($1) }
        #expect(abs(row.midX - 500) < 1)
        // Gone once held.
        #expect(Self.caps(document, at: 2000 + KeycapEffect.holdMS + 10, clip: clip).isEmpty)
    }

    @Test func theNextShortcutTakesOverAndTheOneBeforeGoesOutUnderIt() {
        let (document, clip) = Self.document([Self.save, Self.undo])
        // Both while the first goes out under the second...
        #expect(Self.caps(document, at: 2650, clip: clip).count == 8)
        // ...then only the second.
        #expect(Self.caps(document, at: 2900, clip: clip).count == 4)
    }

    @Test func autoMovesThemToTheTopWhenTheClicksAreLow() {
        let low = PointerClick(downMS: 2100, upMS: nil, point: CGPoint(x: 1000, y: 950), button: .left)
        let (document, clip) = Self.document([Self.save], clicks: [low])
        let plates = Self.caps(document, at: 2500, clip: clip).filter {
            if case .annotation = $0.content { return true } else { return false }
        }
        #expect(plates.allSatisfy { $0.frame.maxY < 150 })
    }

    @Test func theyComeInInAFifthOfASecondWithNoStepFrame() throws {
        let (document, clip) = Self.document([Self.save])
        #expect((150...300).contains(KeycapEffect.inMS))
        #expect((150...300).contains(KeycapEffect.outMS))
        var levels: [Double] = []
        for ms in stride(from: 2000, through: 2000 + KeycapEffect.inMS, by: 11) {
            levels.append(Self.caps(document, at: ms, clip: clip).first?.style.opacity ?? 0)
        }
        #expect(levels.first ?? 1 < 0.05)
        #expect(levels.last ?? 0 > 0.99)
        for (a, b) in zip(levels, levels.dropFirst()) {
            #expect(b >= a - 1e-9)
            #expect(b - a < 0.5)
        }
    }

    @Test func aHiddenShortcutIsNotDrawnAndTheSwitchOffDrawsNone() {
        var (document, clip) = Self.document([Self.save])
        document.setKeycaps(onClip: clip, recorded: nil) { $0.hiddenIDs = [Self.save.id] }
        #expect(Self.caps(document, at: 2500, clip: clip).isEmpty)
        document.setKeycaps(onClip: clip, recorded: nil) {
            $0.hiddenIDs = nil
            $0.isOn = false
        }
        #expect(Self.caps(document, at: 2500, clip: clip).isEmpty)
    }

    @Test func theKeptShortcutsAreSaved() throws {
        let (document, clip) = Self.document([Self.save])
        let layer = try #require(document.layer(id: clip))
        let read = try JSONDecoder().decode(Layer.self, from: JSONEncoder().encode(layer))
        #expect(read.keycaps == layer.keycaps)
        #expect(read.keycaps?.recorded?.count == 1)
    }
}
