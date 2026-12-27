import Foundation
import PhotonzCore
import Testing

/// The Sculpting track: a head from a ball, with what is on the clay's bar.
/// That every step finds its control and moves on is what
/// `tutorial-sculpt-a-head-walk` proves in a live window.
@Suite("Tutorials: the Sculpting track")
struct TutorialSculptingTrackTests {

    private var guide: TutorialGuide { TutorialGuides.sculptAHead }

    @Test func helpOffersItWithNothingSwitchedOn() {
        let settings = FeatureCatalog.defaultSettings(for: .next)
        let offered = TutorialCatalog.guides(enabled: { settings.isEnabled($0) })
        #expect(offered.filter { $0.track == .sculpting }.map(\.id) == ["sculpt-a-head"])
        #expect(TutorialCatalog.populatedTracks(in: offered).contains(.sculpting))
    }

    @Test func itGoesInTheOrderAHeadIsMade() {
        #expect(guide.steps.map(\.id) == ["both-sides", "an-egg", "from-the-side", "the-jaw", "the-neck", "face-on", "the-eyes",
                                          "the-nose", "the-mouth", "the-ears", "smooth-it", "now-a-real-one"])
        #expect(guide.sample == .ballOfClay)
    }

    @Test func everyStepButTheLastWaitsForThePerson() {
        #expect(guide.steps.dropLast().allSatisfy { $0.waits })
        #expect(guide.steps.last?.waits == false)
    }

    @Test func aStepRingsTheToolItWaitsFor() {
        for step in guide.steps {
            guard case .clayWorked(let tool)? = step.advance.trigger else { continue }
            // A brush with no button of its own is behind Brushes.
            #expect(step.anchor == (SculptTool.bar.contains(tool) ? .clay(tool) : .clayBrushes), "\(step.id)")
            #expect(SculptTool.bar.contains(tool) || step.body.contains("Brushes"), "\(step.id)")
            #expect(step.body.contains(tool.title), "\(step.id) does not name \(tool.title)")
        }
    }

    @Test("A card about a tool stands over the bar, never on the tools beside it")
    func cardsKeepOffTheBar() {
        for step in guide.steps where step.anchor != .viewCube && step.anchor != .clayView {
            #expect(step.side == .above, "\(step.id)")
        }
    }

    @Test("It stands clear of the words the bar says over itself: a card on them hid every hint")
    func cardsLeaveTheWordsRoom() {
        // The words' capsule on the window a stranger was given: over the bar.
        let words = CGRect(x: 440, y: 809, width: 300, height: 27)
        for step in guide.steps where step.side == .above {
            let placed = TutorialCalloutLayout.place(anchor: CGRect(x: 660, y: 847, width: 118, height: 36), size: CGSize(width: 320, height: 118),
                                                     container: CGRect(x: 0, y: 0, width: 1440, height: 900), preferred: .above,
                                                     gap: TutorialCalloutLayout.gap(over: step.anchor))
            // With the beak's own room under it.
            #expect(placed.side == .above && placed.frame.maxY + 9 < words.minY, "\(step.id)")
        }
        #expect(TutorialCalloutLayout.gap(over: .viewCube) == TutorialCalloutLayout.gap)
    }

    @Test func theWordsAreShortAndTheTimeIsHonest() {
        #expect(TutorialLength.claimIsHonest(for: guide), "\(TutorialLength.estimatedSeconds(for: guide)) seconds")
        #expect(guide.steps.allSatisfy { $0.body.count <= 180 && $0.title.count <= 30 })
        #expect(TutorialCatalogCheck.problems() == [])
    }

    @Test func turningTheViewIsAskedAndDoingSomethingIsHeard() {
        var run = TutorialRun(guide: guide, startingAt: 2)
        #expect(run.waitsOnAValue && !run.isSatisfied(by: .claySeen(.right)))
        run.advance()
        #expect(!run.waitsOnAValue)
        #expect(run.isSatisfied(by: .clayWorked(.addClay)) && !run.isSatisfied(by: .clayWorked(.push)) && !run.isSatisfied(by: .editMade))
    }

    @Test("The ball of clay opens on a page as large as a window, so every tool on the bar has room")
    func room() {
        #expect(TutorialSampleScreen.canvasSize(for: .ballOfClay).width >= 1400)
        #expect(TutorialSampleScreen.canvasSize(for: .blankPage) == TutorialSampleScreen.canvasSize)
    }
}
