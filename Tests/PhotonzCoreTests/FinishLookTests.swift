import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// **One look over the whole edit** (task
/// `a-finish-pass-for-the-whole-edit-one-look-with-g`): a finish is a colour
/// grade track at the very top wearing a grade (with lift, gamma, gain, one
/// accent and a vignette), a bloom and grain, so a person edits it with the
/// rows they already know and read_document shows it as that track.
@Suite("Looks: one finish over the whole edit")
struct FinishLookTests {

    static let canvas = CGSize(width: 160, height: 90)

    static func video(lengthMS: Int = 8000) -> PhotonzDocument {
        var clip = Layer(name: "beach.mov", content: .image(ImageRef(pixelSize: Self.canvas)),
                         frame: CGRect(origin: .zero, size: canvas))
        clip.time = LayerTime(inMS: 0, outMS: lengthMS)
        var title = Layer(name: "Hello", content: .image(ImageRef(pixelSize: Self.canvas)),
                          frame: CGRect(origin: .zero, size: canvas))
        title.time = LayerTime(inMS: 1000, outMS: 3000)
        var document = PhotonzDocument(canvasSize: canvas, layers: [clip, title])
        document.durationMS = lengthMS
        return document
    }

    @Test("Six or more looks, each named for what it looks like")
    func theLooks() {
        #expect(FinishLook.allCases.count >= 6)
        let titles = FinishLook.allCases.map(\.title)
        #expect(Set(titles).count == titles.count)
        #expect(titles.contains("Cinematic Dark"))
        #expect(titles.contains("Mono Accent"))
        for look in FinishLook.allCases {
            #expect(FinishLook(title: look.title) == look)
            #expect(FinishLook(rawValue: look.rawValue) == look)
        }
    }

    @Test("Every look wears a grade, a bloom and grain, and each of them changes the picture")
    func everyLookWearsTheFinish() throws {
        for look in FinishLook.allCases {
            let effects = look.effects
            let grade = try #require(effects.compactMap(\.colorGrade).first, "\(look)")
            let bloom = try #require(effects.compactMap(\.bloom).first, "\(look)")
            let grain = try #require(effects.compactMap(\.grain).first, "\(look)")
            #expect(grade.paints && bloom.paints && grain.paints, "\(look)")
            // Fine grain: enough to break bands in the exported movie
            // (`FinishLookBandingExportTests`), never a texture that is the
            // look (the research's 1 to 3 percent, about 3 to 4 percent of a
            // level's reach at 28 to 32 on our slider).
            #expect(grain.amount >= 28 && grain.amount <= 34, "\(look) grain \(grain.amount)")
            #expect(grade.vignette > 0, "\(look) has no vignette")
            // Pinned kinds in their pinned order, as the plus would have put them.
            var style = LayerStyle()
            for effect in effects { style.effects.insert(effect, at: style.insertionIndex(for: effect.kind)) }
            #expect(style.effects.map(\.kind) == effects.map(\.kind), "\(look)")
        }
        // The looks are different from each other.
        #expect(Set(FinishLook.allCases.map(\.effects)).count == FinishLook.allCases.count)
    }

    @Test("Mono Accent keeps one colour and greys the rest")
    func monoAccent() throws {
        let grade = try #require(FinishLook.monoAccent.effects.compactMap(\.colorGrade).first)
        #expect(grade.accent >= 90)
    }

    @Test("Adding a look puts one grade over the whole edit, on its own track at the very top")
    func addingALook() throws {
        var document = Self.video()
        let added = document.addLook(.warmFilm)
        let id = try #require(added)
        let layer = try #require(document.layer(id: id))
        #expect(layer.isColorGrade)
        #expect(layer.name == "Warm Film")
        #expect(layer.time == LayerTime(inMS: 0, outMS: 8000))
        #expect(layer.frame == CGRect(origin: .zero, size: Self.canvas))
        #expect(layer.style.effects == FinishLook.warmFilm.effects)
        #expect(document.layers.last?.id == id)
        let top = try #require(document.timelineTracks.first)
        #expect(top.name == FinishLook.trackName)
        #expect(layer.trackID == top.id)
        #expect(document.lookLayerID == id)
    }

    @Test("A look added with the playhead part way still covers the whole edit")
    func aLookIgnoresThePlayhead() throws {
        var document = Self.video()
        let added = document.addLook(.neonNight)
        let id = try #require(added)
        #expect(document.layer(id: id)?.time?.inMS == 0)
    }

    @Test("Choosing another look replaces the one there, in place, rather than stacking a second")
    func anotherLookReplaces() throws {
        var document = Self.video()
        let firstAdded = document.addLook(.warmFilm)
        let first = try #require(firstAdded)
        let trackCount = document.timelineTracks.count
        let secondAdded = document.addLook(.cinematicDark)
        let second = try #require(secondAdded)
        #expect(second == first)
        #expect(document.timelineTracks.count == trackCount)
        let layer = try #require(document.layer(id: first))
        #expect(layer.name == "Cinematic Dark")
        #expect(layer.style.effects == FinishLook.cinematicDark.effects)
        #expect(document.allLayers.filter(\.isColorGrade).count == 1)
    }

    @Test("A grade the person added by hand is never taken for a look")
    func aHandGradeIsNotALook() throws {
        var document = Self.video()
        let handAdded = document.addColorGrade(atMS: 0)
        let hand = try #require(handAdded)
        let lookAdded = document.addLook(.cleanBright)
        let look = try #require(lookAdded)
        #expect(hand != look)
        #expect(document.layer(id: hand)?.style.colorGrade == .starting)
    }

    @Test("A document with no time takes no look")
    func aPictureTakesNoLook() {
        var document = PhotonzDocument(canvasSize: Self.canvas, layers: [])
        #expect(document.addLook(.warmFilm) == nil)
    }

    @Test("A grade's new values are written only when they are off their middles, and read back")
    func gradeCoding() throws {
        let grade = ColorGradeEffect(lift: 8, gamma: -5, gain: 3, accentHue: 30, accent: 40, vignette: 25)
        let data = try JSONEncoder().encode(grade)
        #expect(try JSONDecoder().decode(ColorGradeEffect.self, from: data) == grade)
        let plain = String(decoding: try JSONEncoder().encode(ColorGradeEffect.starting), as: UTF8.self)
        #expect(!plain.contains("lift") && !plain.contains("vignette"))
        // A file from before the look values opens with them at their middles.
        let old = try JSONDecoder().decode(ColorGradeEffect.self, from: Data(#"{"temperature":20}"#.utf8))
        #expect(old.lift == 0 && old.accent == 0 && old.vignette == 0)
        #expect(ColorGradeEffect(lift: 1).paints)
        #expect(ColorGradeEffect(vignette: 1).paints)
        #expect(ColorGradeEffect(accent: 1).paints)
        // A hue with no accent on it changes nothing.
        #expect(!ColorGradeEffect(accentHue: 200).paints)
    }

    @Test("Every grade value is a keyable row, in Lumetri's order")
    func gradeRows() {
        #expect(MotionProperty.gradeProperties.map(\.title) ==
                ["Temperature", "Tint", "Exposure", "Contrast", "Lift", "Gamma", "Gain",
                 "Saturation", "Accent hue", "Accent", "Vignette"])
        var grade = ColorGradeEffect.neutral
        for property in MotionProperty.gradeProperties {
            let range = property.gradeRange ?? 0...0
            grade.set(property, to: range.upperBound + 1000)
            #expect(grade.value(of: property) == range.upperBound, "\(property)")
        }
    }

    @Test("A bloom is written with only what it does and reads back the same")
    func bloomCoding() throws {
        let bloom = BloomEffect(amount: 30, halation: 20, fringe: 10)
        let effect = LayerEffect.bloom(bloom)
        let data = try JSONEncoder().encode(effect)
        #expect(try JSONDecoder().decode(LayerEffect.self, from: data) == effect)
        #expect(String(decoding: data, as: UTF8.self).contains(#""kind":"bloom""#))
        #expect(!BloomEffect(amount: 0).paints)
        #expect(BloomEffect(amount: 0, fringe: 5).paints)
        #expect(BloomEffect(amount: 500).amount == 100)
    }

    @Test("An agent reads a look back as the grade track it is, and tunes its bloom with set_effect")
    func agentReach() throws {
        var document = Self.video()
        let added = document.addLook(.neonNight)
        let id = try #require(added)
        let layer = try #require(document.layer(id: id))
        let read = try #require(AgentDocumentRead.effectSettings(of: layer))
        let grade = try #require(read.first { $0.kind == "colorGrade" })
        #expect(grade.gradeVignette != nil)
        let bloom = try #require(read.first { $0.kind == "bloom" })
        #expect(bloom.amount != nil)
        let index = try #require(layer.style.effects.firstIndex { $0.kind == .bloom })
        var change = AgentEffectChange(layer: "x", index: index, amount: 10)
        change.halation = 55
        change.fringe = 5
        let changed = try layer.style.agentChangingEffect(change).get()
        #expect(changed.effects[index].bloom == BloomEffect(amount: 10, halation: 55, fringe: 5))
        // A halation on something that is not a bloom is refused by name.
        let gradeIndex = try #require(layer.style.effects.firstIndex { $0.kind == .colorGrade })
        var wrong = AgentEffectChange(layer: "x", index: gradeIndex)
        wrong.halation = 5
        #expect(throws: AgentToolError.self) { try layer.style.agentChangingEffect(wrong).get() }
    }
}
