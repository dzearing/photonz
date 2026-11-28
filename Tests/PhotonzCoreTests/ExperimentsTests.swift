import Foundation
import Testing
@testable import PhotonzCore

@Suite("Release")
struct ReleaseTests {

    @Test func publicIsTheDefault() {
        #expect(Release.default == .current)
        #expect(Release.current.isDefault)
        #expect(!Release.next.isDefault)
    }

    @Test func rawValuesAreStableStorageIdentifiers() {
        // Persisted in UserDefaults — renaming these silently resets people.
        #expect(Release.current.rawValue == "current")
        #expect(Release.next.rawValue == "next")
    }

    @Test func everyReleaseHasCopyAndItsOwnNamespace() {
        var namespaces: Set<String> = []
        for release in Release.allCases {
            #expect(!release.title.isEmpty)
            #expect(!release.tagline.isEmpty)
            namespaces.insert(release.storageNamespace)
        }
        #expect(namespaces.count == Release.allCases.count)
    }

    @Test func roundTripsThroughCodable() throws {
        let data = try JSONEncoder().encode(Release.next)
        #expect(try JSONDecoder().decode(Release.self, from: data) == .next)
    }
}

@Suite("FeatureParameterValue")
struct FeatureParameterValueTests {

    @Test func reportsItsKind() {
        #expect(FeatureParameterValue.number(3).kind == .number)
        #expect(FeatureParameterValue.string("hi").kind == .string)
        #expect(FeatureParameterValue.boolean(true).kind == .boolean)
        #expect(FeatureParameterValue.enumeration(cases: ["A", "B"], selection: "B").kind == .enumeration)
    }

    @Test func typedAccessorsOnlyAnswerForTheirOwnKind() {
        let number = FeatureParameterValue.number(7)
        #expect(number.numberValue == 7)
        #expect(number.stringValue == nil)
        #expect(number.booleanValue == nil)
        #expect(number.enumerationSelection == nil)

        let choice = FeatureParameterValue.enumeration(cases: ["Prefix", "Suffix"], selection: "Suffix")
        #expect(choice.enumerationSelection == "Suffix")
        #expect(choice.enumerationCases == ["Prefix", "Suffix"])
        #expect(choice.stringValue == nil)
    }

    @Test func roundTripsEveryCaseThroughCodable() throws {
        let values: [FeatureParameterValue] = [
            .number(1.5), .string("tag"), .boolean(true),
            .enumeration(cases: ["A", "B"], selection: "A"),
        ]
        for value in values {
            let data = try JSONEncoder().encode(value)
            #expect(try JSONDecoder().decode(FeatureParameterValue.self, from: data) == value)
        }
    }
}

@Suite("FeatureParameter")
struct FeatureParameterTests {

    private func placement() -> FeatureParameter {
        FeatureParameter(name: "placement", label: "Placement",
                         value: .enumeration(cases: ["Prefix", "Suffix"], selection: "Suffix"))
    }

    @Test func acceptsAValueOfTheSameKind() {
        var parameter = FeatureParameter(name: "hold", label: "Hold", value: .number(7))
        parameter.setValue(.number(12))
        #expect(parameter.value.numberValue == 12)
    }

    @Test func ignoresAValueOfTheWrongKind() {
        var parameter = FeatureParameter(name: "hold", label: "Hold", value: .number(7))
        parameter.setValue(.string("twelve"))
        #expect(parameter.value.numberValue == 7)
    }

    @Test func clampsNumbersToTheirBounds() {
        var parameter = FeatureParameter(name: "hold", label: "Hold", value: .number(7),
                                         bounds: NumberBounds(minimum: 1, maximum: 30, step: 1))
        parameter.setValue(.number(500))
        #expect(parameter.value.numberValue == 30)
        parameter.setValue(.number(-4))
        #expect(parameter.value.numberValue == 1)
    }

    @Test func keepsTheDeclaredCasesWhenTheSelectionChanges() {
        var parameter = placement()
        parameter.setValue(.enumeration(cases: ["Nonsense"], selection: "Prefix"))
        #expect(parameter.value.enumerationSelection == "Prefix")
        #expect(parameter.value.enumerationCases == ["Prefix", "Suffix"])
    }

    @Test func ignoresASelectionThatIsNotOneOfTheCases() {
        var parameter = placement()
        parameter.setValue(.enumeration(cases: ["Prefix", "Suffix"], selection: "Sideways"))
        #expect(parameter.value.enumerationSelection == "Suffix")
    }

    @Test func selectingByNameIsShorthandForTheEnumerationCase() {
        var parameter = placement()
        parameter.select("Prefix")
        #expect(parameter.value.enumerationSelection == "Prefix")
        parameter.select("Sideways")
        #expect(parameter.value.enumerationSelection == "Prefix")
    }
}

@Suite("FeatureFlag")
struct FeatureFlagTests {

    private func flag(enabled: Bool = false) -> FeatureFlag {
        FeatureFlag(
            name: "demo", title: "Demo", description: "A flag for tests.", area: .app,
            isEnabled: enabled,
            parameters: [
                FeatureParameter(name: "count", label: "Count", value: .number(2),
                                 bounds: NumberBounds(minimum: 0, maximum: 10, step: 1)),
                FeatureParameter(name: "label", label: "Label", value: .string("hi")),
                FeatureParameter(name: "loud", label: "Loud", value: .boolean(false)),
                FeatureParameter(name: "where", label: "Where",
                                 value: .enumeration(cases: ["Prefix", "Suffix"], selection: "Suffix")),
            ])
    }

    @Test func readsParametersByName() {
        let demo = flag()
        #expect(demo.number("count") == 2)
        #expect(demo.string("label") == "hi")
        #expect(demo.boolean("loud") == false)
        #expect(demo.selection("where") == "Suffix")
        #expect(demo.number("missing") == nil)
    }

    @Test func writesParametersByName() {
        var demo = flag()
        demo.setParameter("count", to: .number(5))
        #expect(demo.number("count") == 5)
    }

    @Test func writingAnUnknownParameterIsANoOp() {
        var demo = flag()
        demo.setParameter("nope", to: .number(5))
        #expect(demo.parameters.count == 4)
    }

    @Test func parameterOrderIsPreservedForTheDialog() {
        #expect(flag().parameters.map(\.name) == ["count", "label", "loud", "where"])
    }
}

@Suite("FeatureFlagSettings")
struct FeatureFlagSettingsTests {

    private var catalog: [FeatureFlag] {
        [
            FeatureFlag(name: "alpha", title: "Alpha", description: "First.", area: .app, isEnabled: false,
                        parameters: [FeatureParameter(name: "size", label: "Size", value: .number(4),
                                                      bounds: NumberBounds(minimum: 1, maximum: 8, step: 1))]),
            FeatureFlag(name: "beta", title: "Beta", description: "Second.", area: .app, isEnabled: true,
                        parameters: [FeatureParameter(name: "mode", label: "Mode",
                                                      value: .enumeration(cases: ["A", "B"], selection: "A"))]),
        ]
    }

    @Test func readsEnabledStateAndValues() {
        let settings = FeatureFlagSettings(flags: catalog)
        #expect(!settings.isEnabled("alpha"))
        #expect(settings.isEnabled("beta"))
        #expect(!settings.isEnabled("unknown"))
        #expect(settings.number("alpha", "size") == 4)
        #expect(settings.selection("beta", "mode") == "A")
    }

    @Test func togglesAndEditsFlags() {
        var settings = FeatureFlagSettings(flags: catalog)
        settings.setEnabled(true, for: "alpha")
        settings.setParameter("size", of: "alpha", to: .number(6))
        #expect(settings.isEnabled("alpha"))
        #expect(settings.number("alpha", "size") == 6)
    }

    @Test func reconcileKeepsStoredStateForFlagsThatStillExist() {
        var stored = FeatureFlagSettings(flags: catalog)
        stored.setEnabled(true, for: "alpha")
        stored.setParameter("size", of: "alpha", to: .number(7))
        let merged = stored.reconciled(with: catalog)
        #expect(merged.isEnabled("alpha"))
        #expect(merged.number("alpha", "size") == 7)
    }

    @Test func reconcileDropsFlagsThatAreNoLongerInTheCatalog() {
        let stale = FeatureFlagSettings(flags: [
            FeatureFlag(name: "gone", title: "Gone", description: "Removed.", area: .app, isEnabled: true, parameters: []),
        ])
        let merged = stale.reconciled(with: catalog)
        #expect(merged.flags.map(\.name) == ["alpha", "beta"])
    }

    @Test func reconcileAddsNewCatalogFlagsWithTheirDefaults() {
        let merged = FeatureFlagSettings(flags: []).reconciled(with: catalog)
        #expect(merged.flags.map(\.name) == ["alpha", "beta"])
        #expect(merged.isEnabled("beta"))
        #expect(merged.number("alpha", "size") == 4)
    }

    @Test func reconcileTakesCopyAndBoundsFromTheCatalogNotFromStorage() {
        let stale = FeatureFlagSettings(flags: [
            FeatureFlag(name: "alpha", title: "Old name", description: "Old words.", area: .app, isEnabled: true,
                        parameters: [FeatureParameter(name: "size", label: "Old label", value: .number(99))]),
        ])
        let merged = stale.reconciled(with: catalog)
        let alpha = merged.flag(named: "alpha")
        #expect(alpha?.title == "Alpha")
        #expect(alpha?.description == "First.")
        #expect(alpha?.parameter(named: "size")?.label == "Size")
        // Stored 99 is out of the catalog's bounds, so it clamps.
        #expect(alpha?.number("size") == 8)
    }

    @Test func reconcileFallsBackWhenAStoredValueChangedType() {
        let stale = FeatureFlagSettings(flags: [
            FeatureFlag(name: "alpha", title: "Alpha", description: "First.", area: .app, isEnabled: false,
                        parameters: [FeatureParameter(name: "size", label: "Size", value: .string("big"))]),
        ])
        #expect(stale.reconciled(with: catalog).number("alpha", "size") == 4)
    }

    @Test func reconcileRejectsAnEnumSelectionThatIsNoLongerOffered() {
        let stale = FeatureFlagSettings(flags: [
            FeatureFlag(name: "beta", title: "Beta", description: "Second.", area: .app, isEnabled: true,
                        parameters: [FeatureParameter(name: "mode", label: "Mode",
                                                      value: .enumeration(cases: ["A", "B", "C"], selection: "C"))]),
        ])
        let merged = stale.reconciled(with: catalog)
        #expect(merged.selection("beta", "mode") == "A")
        #expect(merged.flag(named: "beta")?.parameter(named: "mode")?.value.enumerationCases == ["A", "B"])
    }

    @Test func searchWithNoQueryReturnsEverything() {
        let settings = FeatureFlagSettings(flags: catalog)
        #expect(settings.flags(matching: "").map(\.name) == ["alpha", "beta"])
        #expect(settings.flags(matching: "   ").map(\.name) == ["alpha", "beta"])
    }

    @Test func searchMatchesTitleCaseInsensitively() {
        #expect(FeatureFlagSettings(flags: catalog).flags(matching: "BET").map(\.name) == ["beta"])
    }

    @Test func searchMatchesDescriptionAndParameterLabels() {
        let settings = FeatureFlagSettings(flags: catalog)
        #expect(settings.flags(matching: "second").map(\.name) == ["beta"])
        #expect(settings.flags(matching: "size").map(\.name) == ["alpha"])
    }

    @Test func searchNeedsEveryTermToMatchSomewhere() {
        let settings = FeatureFlagSettings(flags: catalog)
        #expect(settings.flags(matching: "beta mode").map(\.name) == ["beta"])
        #expect(settings.flags(matching: "beta size").isEmpty)
    }

    @Test func searchWithNoMatchesComesBackEmpty() {
        #expect(FeatureFlagSettings(flags: catalog).flags(matching: "zzz").isEmpty)
    }

    @Test func roundTripsThroughCodable() throws {
        var settings = FeatureFlagSettings(flags: catalog)
        settings.setEnabled(true, for: "alpha")
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(FeatureFlagSettings.self, from: data) == settings)
    }
}

@Suite("FeatureCatalog")
struct FeatureCatalogTests {

    @Test func everyReleaseGetsAFlagList() {
        for release in Release.allCases {
            #expect(!FeatureCatalog.flags(for: release).isEmpty)
        }
    }

    @Test func namesAreUniqueAndParameterNamesAreUniquePerFlag() {
        for release in Release.allCases {
            let flags = FeatureCatalog.flags(for: release)
            #expect(Set(flags.map(\.name)).count == flags.count)
            for flag in flags {
                #expect(Set(flag.parameters.map(\.name)).count == flag.parameters.count)
                #expect(!flag.title.isEmpty)
                #expect(!flag.description.isEmpty)
            }
        }
    }

    @Test func theReleaseTagFlagIsOnInNextAndOffInCurrent() {
        // Next announces itself in window titles; Current stays untouched.
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.releaseTagFlag))
        #expect(!FeatureCatalog.defaultSettings(for: .current).isEnabled(FeatureCatalog.releaseTagFlag))
    }

    @Test func theReleaseTagLabelDefaultsToTheReleaseName() {
        #expect(FeatureCatalog.defaultSettings(for: .next)
            .string(FeatureCatalog.releaseTagFlag, FeatureCatalog.releaseTagLabel) == Release.next.title)
    }

    @Test func theMeasureModesFlagIsNextOnlyAndOnByDefault() {
        // Distance, Size and Gap are how the Measure tool works in Next. Current
        // never sees them, so the tool there stays the plain two-point caliper.
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.measureModesFlag))
        #expect(FeatureCatalog.flags(for: .next).contains { $0.name == FeatureCatalog.measureModesFlag })
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.measureModesFlag })
    }

    @Test func savingAColorAsAStyleIsNextOnlyAndOnByDefault() {
        // Named colors are a Next idea: Current's colors stay one-offs and it
        // never sees this flag.
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.stylesFlag))
        #expect(FeatureCatalog.flags(for: .next).contains { $0.name == FeatureCatalog.stylesFlag })
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.stylesFlag })
    }

    @Test func theStarterComponentsAreNextOnlyAndOnByDefault() {
        // A shelf that arrives stocked is a Next idea: Current has no Library
        // to stock, and never sees this flag.
        #expect(FeatureCatalog.defaultSettings(for: .next)
            .isEnabled(FeatureCatalog.starterComponentsFlag))
        #expect(FeatureCatalog.flags(for: .next)
            .contains { $0.name == FeatureCatalog.starterComponentsFlag })
        #expect(!FeatureCatalog.flags(for: .current)
            .contains { $0.name == FeatureCatalog.starterComponentsFlag })
    }

    @Test func startingFromABlankCanvasIsNextOnlyAndOnByDefault() {
        // Starting from nothing is a Next idea: Current's empty window keeps
        // offering open, capture and paste only, and never sees this flag.
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.blankCanvasFlag))
        #expect(FeatureCatalog.flags(for: .next).contains { $0.name == FeatureCatalog.blankCanvasFlag })
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.blankCanvasFlag })
    }

    // Measure modes carries no switches of its own. The one it used to have,
    // "Distance lands when you let go", was turned down on 2026-09-02 and
    // taken out: a switch that offers a gesture nobody chose is how the
    // product ends up meaning two things at once.
    @Test func measureModesOffersNoDistanceDragSwitch() {
        let modes = FeatureCatalog.flags(for: .next)
            .first { $0.name == FeatureCatalog.measureModesFlag }
        #expect(modes?.parameters.isEmpty == true)
        #expect(modes?.parameter(named: "distance-on-release") == nil)
    }

    @Test func theWindowCaptureFlagIsNextOnlyAndOnByDefault() {
        // Most redlines start from one app window: during a region capture the
        // window under the pointer lights up and a click captures it. Next only.
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.windowCaptureFlag))
        #expect(FeatureCatalog.flags(for: .next).contains { $0.name == FeatureCatalog.windowCaptureFlag })
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.windowCaptureFlag })
        #expect(FeatureCatalog.windowCaptureFlag == "next-window-capture")
    }

    @Test func theGeometryFieldsFlagIsNextOnlyAndOnByDefault() {
        // Building UI to a spec needs numbers, not a drag that lands near
        // enough: the inspector's typed X, Y, W and H. Next only, so Current
        // stays drag only.
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.geometryFieldsFlag))
        #expect(FeatureCatalog.flags(for: .next).contains { $0.name == FeatureCatalog.geometryFieldsFlag })
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.geometryFieldsFlag })
        #expect(FeatureCatalog.geometryFieldsFlag == "next-geometry-fields")
    }

    @Test func theCaptureLoupeFlagIsGoneAndCannotComeBack() {
        // The magnifier that rode beside the pointer during a region capture was
        // filed as competitor parity and rejected on sight: a drag shows the box
        // and its size, nothing else. It is deleted rather than defaulted off, so
        // nobody has anything to switch off, and a settings file left over from
        // when it shipped cannot bring it back.
        #expect(!FeatureCatalog.flags(for: .next).contains { $0.name == "next-capture-loupe" })
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == "next-capture-loupe" })
        #expect(!FeatureCatalog.defaultSettings(for: .next).isEnabled("next-capture-loupe"))
        var stale = FeatureCatalog.defaultSettings(for: .next)
        stale.setEnabled(true, for: "next-capture-loupe")
        #expect(!FeatureCatalog.flags(for: .next).contains { $0.name == "next-capture-loupe" })
    }

    @Test func theHoverMeasureFlagIsGoneNowThatMeasureHasModes() {
        // Hover-to-measure was an always-on readout that nobody asked for, and
        // playtesting killed it. Its successor is not a flag: Size is one of the
        // Measure tool's explicit modes, so there is nothing left to toggle.
        #expect(!FeatureCatalog.flags(for: .next).contains { $0.name == "next-measure-hover" })
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == "next-measure-hover" })
    }

    @Test func theAlignmentFlagIsNextOnlyAndOnByDefault() {
        // Section 9 of docs/design/next-measure.md (decision D1): alignment
        // checks exist only in Next (default on there) with a px tolerance.
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.measureAlignFlag))
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.measureAlignFlag })
        #expect(FeatureCatalog.defaultSettings(for: .next)
            .number(FeatureCatalog.measureAlignFlag, FeatureCatalog.measureAlignTolerance) == 1)
    }

    @Test func theMeasurePanelFlagIsNextOnlyAndOnByDefault() {
        // Sections 6-7 of docs/design/next-measure.md: the Measurements panel
        // and spec-list export exist only in Next, default on there.
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.measurePanelFlag))
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.measurePanelFlag })
    }

    @Test func theReadoutSlideFlagIsNextOnlyAndOnByDefault() {
        // Dragging a measurement's number moves it along its own line as well
        // as across it. Next only; Current can still only push it away.
        #expect(FeatureCatalog.measureReadoutSlideFlag == "next-measure-readout-slide")
        #expect(FeatureCatalog.defaultSettings(for: .next)
            .isEnabled(FeatureCatalog.measureReadoutSlideFlag))
        #expect(FeatureCatalog.flags(for: .next)
            .contains { $0.name == FeatureCatalog.measureReadoutSlideFlag })
        #expect(!FeatureCatalog.flags(for: .current)
            .contains { $0.name == FeatureCatalog.measureReadoutSlideFlag })
        #expect(!FeatureCatalog.defaultSettings(for: .current)
            .isEnabled(FeatureCatalog.measureReadoutSlideFlag))
    }

    @Test func theSoundOnThePanelGroundFlagIsNextOnlyAndOnByDefault() {
        // video-audio.html draws a sound on the panel's own ground with a thin
        // edge in its lane's colour; video.html draws it green. The card on
        // which to build was answered on 2026-10-20: the panel's ground.
        #expect(FeatureCatalog.soundOnThePanelGroundFlag == "next-sound-on-the-panel-ground")
        #expect(FeatureCatalog.flags(for: .next).contains { $0.name == FeatureCatalog.soundOnThePanelGroundFlag })
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.soundOnThePanelGroundFlag))
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.soundOnThePanelGroundFlag })
    }

    @Test func thePanelWithTheSlideFlagIsNextOnlyAndOffByDefault() {
        // Edit's panel built behind View too, so it comes in with the slide:
        // everything lands at once, and the slide draws about 50 pictures a
        // second instead of 90 (2026-10-02). Off until the user has weighed it.
        #expect(FeatureCatalog.panelWithTheSlideFlag == "next-panel-with-the-slide")
        #expect(FeatureCatalog.flags(for: .next).contains { $0.name == FeatureCatalog.panelWithTheSlideFlag })
        #expect(!FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.panelWithTheSlideFlag))
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.panelWithTheSlideFlag })
    }

    @Test func theSolidPickedRingFlagIsNextOnlyAndOnByDefault() {
        // A picked layer wears the mocks' solid accent ring. Next only;
        // Current keeps the dotted blue line.
        #expect(FeatureCatalog.solidPickedRingFlag == "next-solid-picked-ring")
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.solidPickedRingFlag))
        #expect(FeatureCatalog.flags(for: .next).contains { $0.name == FeatureCatalog.solidPickedRingFlag })
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.solidPickedRingFlag })
        #expect(!FeatureCatalog.defaultSettings(for: .current).isEnabled(FeatureCatalog.solidPickedRingFlag))
    }

    @Test func theBoxPickedRingFlagIsNextOnlyAndOnByDefault() {
        // A picked rounded shape is ringed round its box, as the mocks draw it,
        // not round its curve. Next only; Current keeps the curve.
        #expect(FeatureCatalog.boxPickedRingFlag == "next-picked-ring-hugs-the-box")
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.boxPickedRingFlag))
        #expect(FeatureCatalog.flags(for: .next).contains { $0.name == FeatureCatalog.boxPickedRingFlag })
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.boxPickedRingFlag })
        #expect(!FeatureCatalog.defaultSettings(for: .current).isEnabled(FeatureCatalog.boxPickedRingFlag))
    }

    @Test func theGrabCueFlagIsNextOnlyAndOnByDefault() {
        // The pointer becomes a hand over a pill that drags on its own (an
        // arrow's caption, a measurement's number). Next only; Current keeps
        // the plain arrow everywhere.
        #expect(FeatureCatalog.grabCueFlag == "next-grab-cue")
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.grabCueFlag))
        #expect(FeatureCatalog.flags(for: .next).contains { $0.name == FeatureCatalog.grabCueFlag })
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.grabCueFlag })
        #expect(!FeatureCatalog.defaultSettings(for: .current).isEnabled(FeatureCatalog.grabCueFlag))
    }

    @Test func theToolGroupsFlagIsNextOnlyAndOnByDefault() {
        // The tool bar groups tools into families (Shapes share a slot, Resize
        // rides in the Crop flyout). Next only; Current keeps one button per tool.
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.toolGroupsFlag))
        #expect(FeatureCatalog.flags(for: .next).contains { $0.name == FeatureCatalog.toolGroupsFlag })
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.toolGroupsFlag })
        #expect(FeatureCatalog.toolGroupsFlag == "next-tool-groups")
    }

    @Test func theVideoToolBarFlagIsNextOnlyAndOnByDefault() {
        // A document with time folds the bar to Select, Blade, Title, Shape
        // and Measure. Next only; Current's video keeps the picture's bar.
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.videoToolBarFlag))
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.videoToolBarFlag })
        #expect(FeatureCatalog.videoToolBarFlag == "next-video-tool-bar")
    }

    @Test func theOneGlassToolBarFlagIsNextOnlyAndOnByDefault() {
        // The tools, the colour pair and the zoom are one glass bar with
        // hairlines, as the mocks draw it. Next only; Current keeps its row
        // of separate capsules.
        #expect(FeatureCatalog.oneGlassToolBarFlag == "next-one-glass-tool-bar")
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.oneGlassToolBarFlag))
        #expect(FeatureCatalog.flags(for: .next).contains { $0.name == FeatureCatalog.oneGlassToolBarFlag })
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.oneGlassToolBarFlag })
        #expect(!FeatureCatalog.defaultSettings(for: .current).isEnabled(FeatureCatalog.oneGlassToolBarFlag))
    }

    @Test func theDesignedSegmentedFlagIsNextOnlyAndOnByDefault() {
        // Every row of side-by-side choices is the design system's segmented
        // control, a capsule with one plate that slides. Next only; Current
        // keeps the system's segmented control.
        #expect(FeatureCatalog.designedSegmentedFlag == "next-designed-segmented")
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.designedSegmentedFlag))
        #expect(FeatureCatalog.flags(for: .next).contains { $0.name == FeatureCatalog.designedSegmentedFlag })
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.designedSegmentedFlag })
        #expect(!FeatureCatalog.defaultSettings(for: .current).isEnabled(FeatureCatalog.designedSegmentedFlag))
    }

    @Test func theSystemGlassThumbFlagIsGoneNowThatItIsTheOnlyThumb() {
        // A temporary comparison (2026-09-29) between the system's Liquid
        // Glass morph and the drawn glide. The user picked the system glass
        // for every segmented control, so the switch and the drawn glide are
        // deleted rather than defaulted: there is nothing left to compare.
        #expect(!FeatureCatalog.flags(for: .next).contains { $0.name == "next-system-glass-thumb" })
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == "next-system-glass-thumb" })
        #expect(!FeatureCatalog.defaultSettings(for: .next).isEnabled("next-system-glass-thumb"))
    }

    @Test func theToolBarFeedbackFlagIsNextOnlyAndOnByDefault() {
        // Tool bar buttons show the shared hover fill and pressed shrink that
        // every other icon button in the app has. Next only; Current keeps
        // its still buttons.
        #expect(FeatureCatalog.toolBarFeedbackFlag == "next-tool-bar-feedback")
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.toolBarFeedbackFlag))
        #expect(FeatureCatalog.flags(for: .next).contains { $0.name == FeatureCatalog.toolBarFeedbackFlag })
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.toolBarFeedbackFlag })
        #expect(!FeatureCatalog.defaultSettings(for: .current).isEnabled(FeatureCatalog.toolBarFeedbackFlag))
    }

    @Test func theToolTipsFlagIsNextOnlyAndOnByDefault() {
        // Every tool bar button explains itself with the design-language
        // tooltip (name plus key) instead of the system help tag. Next only;
        // Current keeps the system tag.
        #expect(FeatureCatalog.toolTipsFlag == "next-tool-tips")
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.toolTipsFlag))
        #expect(FeatureCatalog.flags(for: .next).contains { $0.name == FeatureCatalog.toolTipsFlag })
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.toolTipsFlag })
        #expect(!FeatureCatalog.defaultSettings(for: .current).isEnabled(FeatureCatalog.toolTipsFlag))
    }

    @Test func theToastEditFlagIsNextOnlyAndOnByDefault() {
        // The capture toast used to hide its way into the editor behind a
        // hover. In Next the toast shows an Edit control and names the key;
        // Current keeps the hover-only pencil, so the flag is not offered there.
        #expect(FeatureCatalog.captureToastEditFlag == "next-capture-toast-edit")
        #expect(FeatureCatalog.defaultSettings(for: .next).isEnabled(FeatureCatalog.captureToastEditFlag))
        #expect(FeatureCatalog.flags(for: .next).contains { $0.name == FeatureCatalog.captureToastEditFlag })
        #expect(!FeatureCatalog.flags(for: .current).contains { $0.name == FeatureCatalog.captureToastEditFlag })
        #expect(!FeatureCatalog.defaultSettings(for: .current).isEnabled(FeatureCatalog.captureToastEditFlag))
    }

    @Test func theToastTimingFlagShipsWithTheBuiltInSeconds() {
        let settings = FeatureCatalog.defaultSettings(for: .current)
        #expect(!settings.isEnabled(FeatureCatalog.captureToastTimingFlag))
        #expect(settings.number(FeatureCatalog.captureToastTimingFlag, FeatureCatalog.captureToastHold) == 3.5)
        #expect(settings.number(FeatureCatalog.captureToastTimingFlag, FeatureCatalog.captureToastFade) == 1.5)
    }
}

@Suite("ReleaseTag")
struct ReleaseTagTests {

    @Test func appendsOrPrependsTheTag() {
        #expect(ReleaseTag.decorate("Shot.png", tag: "Next", placement: .suffix, uppercase: false)
            == "Shot.png (Next)")
        #expect(ReleaseTag.decorate("Shot.png", tag: "Next", placement: .prefix, uppercase: false)
            == "(Next) Shot.png")
    }

    @Test func uppercasesOnRequest() {
        #expect(ReleaseTag.decorate("Shot.png", tag: "Next", placement: .suffix, uppercase: true)
            == "Shot.png (NEXT)")
    }

    @Test func aBlankTagLeavesTheTitleAlone() {
        #expect(ReleaseTag.decorate("Shot.png", tag: "   ", placement: .suffix, uppercase: false) == "Shot.png")
    }

    @Test func placementParsesFromTheStoredCaseName() {
        #expect(ReleaseTag.Placement(name: "Prefix") == .prefix)
        #expect(ReleaseTag.Placement(name: "Suffix") == .suffix)
        #expect(ReleaseTag.Placement(name: "Sideways") == nil)
        #expect(ReleaseTag.Placement.allNames == ["Prefix", "Suffix"])
    }
}

@Suite("AppNaming")
struct AppNamingTests {

    @Test func publicKeepsThePlainName() {
        #expect(AppNaming.appName(base: "Photonz", release: .current, isDevBuild: false) == "Photonz")
    }

    @Test func otherReleasesAreNamedAfterThemselves() {
        #expect(AppNaming.appName(base: "Photonz", release: .next, isDevBuild: false) == "Photonz Next")
    }

    @Test func devBuildsKeepTheirSuffixOnTheEnd() {
        #expect(AppNaming.appName(base: "Photonz", release: .current, isDevBuild: true) == "Photonz (Dev)")
        #expect(AppNaming.appName(base: "Photonz", release: .next, isDevBuild: true) == "Photonz Next (Dev)")
    }

    @Test func theBaseNameComesBackOutOfADevBundleName() {
        #expect(AppNaming.baseName(fromBundleName: "Photonz (Dev)") == "Photonz")
        #expect(AppNaming.baseName(fromBundleName: "Photonz") == "Photonz")
    }

    @Test func aNameAlreadyCarryingTheReleaseIsNotDoubled() {
        // Re-deriving from an already-decorated name must be a no-op, so a
        // round trip through the bundle name can't produce "Photonz Next Next".
        let name = AppNaming.appName(base: "Photonz", release: .next, isDevBuild: true)
        #expect(AppNaming.appName(base: AppNaming.baseName(fromBundleName: name),
                                  release: .next, isDevBuild: true) == name)
    }

    @Test func probeBuildsSayProbeSoTheMenuBarTellsThemApart() {
        // The build loop's own app runs alongside the one a person is using;
        // the only thing separating two viewfinder icons is this word.
        #expect(AppNaming.appName(base: "Photonz", release: .next, flavor: .probe)
                == "Photonz Next (Probe)")
        #expect(AppNaming.appName(base: "Photonz", release: .current, flavor: .probe)
                == "Photonz (Probe)")
    }

    @Test func everyFlavorRoundTripsThroughItsBundleName() {
        for flavor in AppFlavor.allCases {
            let name = AppNaming.appName(base: "Photonz", release: .next, flavor: flavor)
            #expect(AppNaming.baseName(fromBundleName: name) == "Photonz")
            #expect(AppNaming.appName(base: AppNaming.baseName(fromBundleName: name),
                                      release: .next, flavor: flavor) == name)
        }
    }
}

@Suite("AppFlavor")
struct AppFlavorTests {

    @Test func theBundleIdSaysWhichBuildThisIs() {
        #expect(AppFlavor(bundleIdentifier: "com.dzearing.photonz") == .release)
        #expect(AppFlavor(bundleIdentifier: "com.dzearing.photonz.dev") == .dev)
        #expect(AppFlavor(bundleIdentifier: "com.dzearing.photonz.probe") == .probe)
    }

    @Test func aBareBuildWithNoBundleCountsAsDev() {
        // `swift build` runs have no Info.plist at all; treating them as
        // release would switch on update checks that report 0.0.0 forever.
        #expect(AppFlavor(bundleIdentifier: nil) == .dev)
    }

    @Test func onlyTheReleaseFlavorIsShippable() {
        #expect(AppFlavor.release.isShipping)
        #expect(!AppFlavor.dev.isShipping)
        #expect(!AppFlavor.probe.isShipping)
    }

    @Test func onlyAProbeDrivenByAWalkHangsTheWalkMarkers() {
        let walk = ["Photonz Probe", "--playtest", "/tmp/walk.json"]
        #expect(AppFlavor.probe.hangsWalkMarkers(arguments: walk))
        // The dev app carries the harness but no walk ever drives it, so the
        // markers would be views a person pays for and nothing reads.
        #expect(!AppFlavor.dev.hangsWalkMarkers(arguments: walk))
        #expect(!AppFlavor.release.hangsWalkMarkers(arguments: walk))
        // A probe opened by hand, or with the flag and no walk after it, is
        // not being walked either: the harness only starts with a script.
        #expect(!AppFlavor.probe.hangsWalkMarkers(arguments: ["Photonz Probe"]))
        #expect(!AppFlavor.probe.hangsWalkMarkers(arguments: ["Photonz Probe", "--playtest"]))
    }

    @Test func onlyTheReleaseFlavorHasNoNameSuffix() {
        #expect(AppFlavor.release.nameSuffix == nil)
        #expect(AppFlavor.dev.nameSuffix == "(Dev)")
        #expect(AppFlavor.probe.nameSuffix == "(Probe)")
    }

    @Test func onlyTheProbeKeepsItsHandsOffTheKeyboardAndMouse() {
        #expect(AppFlavor.release.claimsInputOutsideItself)
        #expect(AppFlavor.dev.claimsInputOutsideItself)
        #expect(!AppFlavor.probe.claimsInputOutsideItself)
    }
}

@Suite("ExperimentsStore")
struct ExperimentsStoreTests {

    @Test func startsOnCurrentWithCatalogDefaults() {
        let store = ExperimentsStore(defaults: InMemoryExperimentsDefaults())
        #expect(store.selectedRelease == .current)
        #expect(store.settings(for: .current) == FeatureCatalog.defaultSettings(for: .current))
    }

    @Test func remembersTheSelectedRelease() {
        let defaults = InMemoryExperimentsDefaults()
        ExperimentsStore(defaults: defaults).selectedRelease = .next
        #expect(ExperimentsStore(defaults: defaults).selectedRelease == .next)
    }

    @Test func anUnknownStoredReleaseFallsBackToCurrent() {
        let defaults = InMemoryExperimentsDefaults()
        defaults.setExperimentsString("legacy", forKey: ExperimentsStore.releaseKey)
        #expect(ExperimentsStore(defaults: defaults).selectedRelease == .current)
    }

    @Test func flagEditsPersistAcrossStores() {
        let defaults = InMemoryExperimentsDefaults()
        let store = ExperimentsStore(defaults: defaults)
        store.setEnabled(true, flag: FeatureCatalog.captureToastTimingFlag, in: .current)
        store.setParameter(FeatureCatalog.captureToastHold,
                           of: FeatureCatalog.captureToastTimingFlag, to: .number(12), in: .current)

        let reopened = ExperimentsStore(defaults: defaults)
        #expect(reopened.settings(for: .current).isEnabled(FeatureCatalog.captureToastTimingFlag))
        #expect(reopened.settings(for: .current)
            .number(FeatureCatalog.captureToastTimingFlag, FeatureCatalog.captureToastHold) == 12)
    }

    @Test func releasesDoNotShareFlagState() {
        let defaults = InMemoryExperimentsDefaults()
        let store = ExperimentsStore(defaults: defaults)
        store.setEnabled(true, flag: FeatureCatalog.captureToastTimingFlag, in: .next)
        #expect(store.settings(for: .next).isEnabled(FeatureCatalog.captureToastTimingFlag))
        #expect(!store.settings(for: .current).isEnabled(FeatureCatalog.captureToastTimingFlag))
        // And the round trip is lossless in both directions.
        let reopened = ExperimentsStore(defaults: defaults)
        #expect(reopened.settings(for: .next).isEnabled(FeatureCatalog.captureToastTimingFlag))
        #expect(!reopened.settings(for: .current).isEnabled(FeatureCatalog.captureToastTimingFlag))
    }

    @Test func eachReleaseWritesToItsOwnKey() {
        let defaults = InMemoryExperimentsDefaults()
        let store = ExperimentsStore(defaults: defaults)
        for release in Release.allCases {
            store.setEnabled(true, flag: FeatureCatalog.captureToastTimingFlag, in: release)
        }
        let keys = Set(Release.allCases.map { ExperimentsStore.settingsKey(for: $0) })
        #expect(keys.count == Release.allCases.count)
        for key in keys { #expect(defaults.experimentsData(forKey: key) != nil) }
    }

    @Test func corruptStoredDataFallsBackToCatalogDefaults() {
        let defaults = InMemoryExperimentsDefaults()
        defaults.setExperimentsData(Data("not json".utf8),
                                    forKey: ExperimentsStore.settingsKey(for: .current))
        #expect(ExperimentsStore(defaults: defaults).settings(for: .current)
            == FeatureCatalog.defaultSettings(for: .current))
    }

    @Test func storedStateIsReconciledWithTheCurrentCatalog() throws {
        // Someone's saved state from an older build: one flag that no longer
        // exists, and nothing about the flags that do.
        let defaults = InMemoryExperimentsDefaults()
        let stale = FeatureFlagSettings(flags: [
            FeatureFlag(name: "retired", title: "Retired", description: "Gone.", area: .app, isEnabled: true, parameters: []),
        ])
        defaults.setExperimentsData(try JSONEncoder().encode(stale),
                                    forKey: ExperimentsStore.settingsKey(for: .current))
        let settings = ExperimentsStore(defaults: defaults).settings(for: .current)
        #expect(settings.flag(named: "retired") == nil)
        #expect(settings.flags.map(\.name) == FeatureCatalog.flags(for: .current).map(\.name))
    }

    @Test func resetRestoresTheCatalogDefaultsForOneReleaseOnly() {
        let defaults = InMemoryExperimentsDefaults()
        let store = ExperimentsStore(defaults: defaults)
        store.setEnabled(true, flag: FeatureCatalog.captureToastTimingFlag, in: .current)
        store.setEnabled(true, flag: FeatureCatalog.captureToastTimingFlag, in: .next)
        store.resetToDefaults(for: .current)
        #expect(store.settings(for: .current) == FeatureCatalog.defaultSettings(for: .current))
        #expect(store.settings(for: .next).isEnabled(FeatureCatalog.captureToastTimingFlag))
    }

    @Test func updateAppliesAnInPlaceEdit() {
        let store = ExperimentsStore(defaults: InMemoryExperimentsDefaults())
        store.update(.next) { $0.setEnabled(true, for: FeatureCatalog.releaseTagFlag) }
        #expect(store.settings(for: .next).isEnabled(FeatureCatalog.releaseTagFlag))
    }
}

@Suite("Feature areas")
struct FeatureAreaTests {

    /// The flags that belong to the app around the work rather than to any one
    /// part of it. This list is the guard rail: a new flag that has not thought
    /// about where it belongs ends up here, and this test fails until it picks
    /// a real part of the app (or is genuinely app chrome and joins the list).
    private let appChrome: Set<String> = [
        // The door agents come in by: the whole app, not one part of it.
        FeatureCatalog.agentChannelFlag,
        // Ask: the title bar's button, Command K and Settings, in every window.
        FeatureCatalog.askFlag,
        FeatureCatalog.releaseTagFlag,
        FeatureCatalog.tutorialsFlag,
        FeatureCatalog.setupTakesNoForAnAnswerFlag,
        // The setup window as steps: the app's own first launch.
        FeatureCatalog.setupStepsFlag,
        FeatureCatalog.settingsWindowFlag,
    ]

    @Test func everyFlagIsDrawnUnderExactlyOneHeading() {
        for release in Release.allCases {
            let settings = FeatureCatalog.defaultSettings(for: release)
            let grouped = settings.flagGroups().flatMap(\.flags).map(\.name)
            #expect(Set(grouped) == Set(settings.flags.map(\.name)))
            #expect(grouped.count == settings.flags.count)
        }
    }

    @Test func headingsFollowTheDeclaredOrder() {
        let areas = FeatureCatalog.defaultSettings(for: .next).flagGroups().map(\.area)
        #expect(areas == FeatureArea.displayOrder.filter(areas.contains))
        #expect(areas.first == .capture)
    }

    @Test func withinAHeadingTheFlagsKeepCatalogOrder() {
        let settings = FeatureCatalog.defaultSettings(for: .next)
        for group in settings.flagGroups() {
            let catalogOrder = settings.flags.filter { $0.area == group.area }.map(\.name)
            #expect(group.flags.map(\.name) == catalogOrder)
        }
    }

    @Test func everyHeadingHasSomethingUnderIt() {
        let areas = Set(FeatureCatalog.defaultSettings(for: .next).flagGroups().map(\.area))
        #expect(areas == Set(FeatureArea.allCases))
    }

    @Test func onlyTheAppsOwnChromeSitsUnderTheAppHeading() {
        let underApp = FeatureCatalog.flags(for: .next).filter { $0.area == .app }.map(\.name)
        #expect(Set(underApp) == appChrome)
    }

    @Test func searchNarrowsAcrossHeadingsAndEmptyOnesDoNotDraw() {
        let settings = FeatureCatalog.defaultSettings(for: .next)
        let groups = settings.flagGroups(matching: "measure")
        #expect(!groups.isEmpty)
        #expect(groups.allSatisfy { !$0.flags.isEmpty })
        // Same flags as the flat search, regrouped: the headings reorder them.
        #expect(Set(groups.flatMap(\.flags).map(\.name))
            == Set(settings.flags(matching: "measure").map(\.name)))
        #expect(groups.count < FeatureArea.allCases.count)
        #expect(settings.flagGroups(matching: "zzzznothing").isEmpty)
    }

    @Test func everyAreaTitleIsPlainWordsAndUnique() {
        let titles = FeatureArea.allCases.map(\.title)
        #expect(Set(titles).count == titles.count)
        #expect(titles.allSatisfy { !$0.isEmpty && $0.first!.isUppercase })
    }

    @Test func stateSavedBeforeFlagsHadAreasStillLoads() throws {
        // Written by a build where FeatureFlag had no `area` at all.
        let json = Data("""
        {"flags":[{"name":"\(FeatureCatalog.releaseTagFlag)","title":"Old","description":"Old.","isEnabled":true,"parameters":[]}]}
        """.utf8)
        let stored = try JSONDecoder().decode(FeatureFlagSettings.self, from: json)
        #expect(stored.flag(named: FeatureCatalog.releaseTagFlag)?.isEnabled == true)
        // And reconciling puts the catalog's own area back on it.
        let live = stored.reconciled(with: FeatureCatalog.flags(for: .next))
        #expect(live.flag(named: FeatureCatalog.releaseTagFlag)?.area == .app)
        #expect(live.isEnabled(FeatureCatalog.releaseTagFlag))
    }
}
