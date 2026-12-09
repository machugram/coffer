import CoreGraphics
import Foundation
import XCTest
@testable import Coffer

@MainActor
final class ApplyPreflightUndoAndShortcutTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("CofferPhase4To6Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        CofferCommandAuth.tokenFileURLOverride = tempRoot.appendingPathComponent("mcp.token")

        // These tests assume a library of two blank starters with no apps. A fresh install now seeds
        // Research and Inbox (with apps), so pre-seed the blank pair to keep each test's apps its own.
        let seed = CofferConfigStore(preferredRootURL: tempRoot)
        var library = try seed.loadOrBootstrap(seedStarterLayouts: false)
        library = try seed.saveLayout(.starterTwoColumn(), in: library)
        _ = try seed.saveLayout(.starterThreeZone(), in: library)
    }

    override func tearDownWithError() throws {
        CofferCommandAuth.tokenFileURLOverride = nil
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    private func commandURL(_ raw: String) throws -> URL {
        var components = try XCTUnwrap(URLComponents(string: raw))
        var items = components.queryItems ?? []
        items.append(URLQueryItem(name: CofferCommandAuth.queryName, value: CofferCommandAuth.ensureToken()))
        components.queryItems = items
        return try XCTUnwrap(components.url)
    }

    func testPreflightFlagsMissingAndAmbiguousWindowsAndCancelHasNoSideEffects() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        var layout = SavedLayout.starterThreeZone(
            id: "dev",
            name: "Dev",
            display: fake.displays[0].reference
        )
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"),
            toZone: "zone-main",
            in: &layout
        )
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.Terminal", displayName: "Terminal"),
            toZone: "zone-top-right",
            in: &layout
        )
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.Notes", displayName: "Notes"),
            toZone: "zone-bottom-right",
            in: &layout
        )
        try state.saveLayout(layout)

        // Safari has 1 window (matched), Terminal has 2 windows (ambiguous), Notes has 0 windows (missing).
        fake.windows = [
            DiscoveredWindow(
                id: "safari-1",
                processIdentifier: 10,
                bundleIdentifier: "com.apple.Safari",
                appDisplayName: "Safari",
                disambiguationLabel: "Window 1",
                frame: CGRect(x: 50, y: 50, width: 600, height: 500),
                isFrontmostApp: true
            ),
            DiscoveredWindow(
                id: "term-1",
                processIdentifier: 20,
                bundleIdentifier: "com.apple.Terminal",
                appDisplayName: "Terminal",
                disambiguationLabel: "Window 1",
                frame: CGRect(x: 100, y: 100, width: 500, height: 400),
                isFrontmostApp: false
            ),
            DiscoveredWindow(
                id: "term-2",
                processIdentifier: 20,
                bundleIdentifier: "com.apple.Terminal",
                appDisplayName: "Terminal",
                disambiguationLabel: "Window 2",
                frame: CGRect(x: 200, y: 200, width: 500, height: 400),
                isFrontmostApp: false
            ),
        ]

        state.beginApplyPreflight(for: layout)
        let plan = try XCTUnwrap(state.activePreflightPlan)
        XCTAssertEqual(plan.plannedMoveCount, 2) // Safari + pre-selected primary Terminal window
        XCTAssertEqual(plan.missingApps.map(\.displayName), ["Notes"])
        XCTAssertEqual(plan.multiWindowApps.map(\.displayName), ["Terminal"])

        // User can also explicitly choose "Leave unmoved" in preflight:
        state.selectAmbiguousWindowInPreflight(zoneID: "zone-top-right", windowID: nil)
        XCTAssertEqual(state.activePreflightPlan?.plannedMoveCount, 1)
        XCTAssertEqual(state.activePreflightPlan?.unresolvedAmbiguousApps.map(\.displayName), ["Terminal"])

        // Cancel has zero side effects on windows.
        state.cancelApplyPreflight()
        XCTAssertNil(state.activePreflightPlan)
        XCTAssertTrue(fake.movedFrames.isEmpty)

        XCTAssertTrue(plan.needsHumanReview)
    }

    func testApplyOrReviewOpensPreflightWhenPlanNeedsChoiceAndAppliesWhenClean() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        var clean = SavedLayout.starterTwoColumn(
            id: "clean",
            name: "Clean",
            display: fake.displays[0].reference
        )
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"),
            toZone: clean.zones[0].id,
            in: &clean
        )
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.finder", displayName: "Finder"),
            toZone: clean.zones[1].id,
            in: &clean
        )
        try state.saveLayout(clean)

        fake.windows = [
            DiscoveredWindow(
                id: "safari-1",
                processIdentifier: 10,
                bundleIdentifier: "com.apple.Safari",
                appDisplayName: "Safari",
                disambiguationLabel: "Window 1",
                frame: CGRect(x: 50, y: 50, width: 600, height: 500),
                isFrontmostApp: true
            ),
            DiscoveredWindow(
                id: "finder-1",
                processIdentifier: 30,
                bundleIdentifier: "com.apple.finder",
                appDisplayName: "Finder",
                disambiguationLabel: "Window 1",
                frame: CGRect(x: 100, y: 100, width: 500, height: 400),
                isFrontmostApp: false
            ),
        ]

        let cleanReport = try XCTUnwrap(state.applyOrReviewLayout(clean, presentEditorForReview: false))
        XCTAssertEqual(cleanReport.movedOutcomes.count, 2)
        XCTAssertNil(state.activePreflightPlan)

        var messy = SavedLayout.starterTwoColumn(
            id: "messy",
            name: "Messy",
            display: fake.displays[0].reference
        )
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.Notes", displayName: "Notes"),
            toZone: messy.zones[0].id,
            in: &messy
        )
        try state.saveLayout(messy)

        let messyReport = state.applyOrReviewLayout(messy, presentEditorForReview: false)
        XCTAssertNil(messyReport)
        let reviewPlan = try XCTUnwrap(state.activePreflightPlan)
        XCTAssertTrue(reviewPlan.needsHumanReview)
        XCTAssertEqual(reviewPlan.missingApps.map(\.displayName), ["Notes"])
    }

    func testDisconnectedDisplayTriggersHumanReviewEvenWithPreselectedFallback() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        let disconnectedMonitor = DisplayReference(
            displayUUID: "unplugged-studio-display",
            localizedName: "Studio Display",
            pixelWidth: 5120,
            pixelHeight: 2880,
            scaleFactor: 2.0
        )
        var layout = SavedLayout.starterTwoColumn(
            id: "desk-only",
            name: "Desk Only",
            display: disconnectedMonitor
        )
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"),
            toZone: layout.zones[0].id,
            in: &layout
        )
        try state.saveLayout(layout)

        fake.windows = [
            DiscoveredWindow(
                id: "safari-1",
                processIdentifier: 10,
                bundleIdentifier: "com.apple.Safari",
                appDisplayName: "Safari",
                disambiguationLabel: "Window 1",
                frame: CGRect(x: 50, y: 50, width: 600, height: 500),
                isFrontmostApp: true
            ),
        ]

        // Apply must open review instead of silently dumping windows onto the connected built-in display.
        let report = state.applyOrReviewLayout(layout, presentEditorForReview: false)
        XCTAssertNil(report)
        let plan = try XCTUnwrap(state.activePreflightPlan)
        XCTAssertNil(plan.resolvedDisplay)
        XCTAssertNotNil(plan.userSelectedFallbackDisplay)
        XCTAssertTrue(plan.needsHumanReview)
        XCTAssertTrue(fake.movedFrames.isEmpty)
    }

    func testQuickPlacementRecordsSingleStepUndo() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        let originalFrame = CGRect(x: 120, y: 90, width: 700, height: 520)
        let safariWindow = DiscoveredWindow(
            id: "safari-1",
            processIdentifier: 10,
            bundleIdentifier: "com.apple.Safari",
            appDisplayName: "Safari",
            disambiguationLabel: "Window 1",
            frame: originalFrame,
            isFrontmostApp: true
        )
        fake.windows = [safariWindow]
        fake.focusedWindow = safariWindow

        let outcome = state.performQuickPlacement(.leftHalf)
        XCTAssertTrue(outcome.isSuccess)
        XCTAssertTrue(state.canUndoLastApply)

        let undoReport = try XCTUnwrap(state.undoLastLayoutApplication())
        XCTAssertEqual(undoReport.restoredCount, 1)
        XCTAssertEqual(fake.movedFrames["safari-1"], originalFrame)
    }

    func testEditorCanvasDraftUndoRedoDividerSnapAndShortcutGlyphs() throws {
        let vm = LayoutEditorViewModel(initialLayout: .starterTwoColumn())
        XCTAssertFalse(vm.canUndoDraftEdit)
        XCTAssertFalse(vm.canRedoDraftEdit)

        let initialZoneCount = vm.draft.zones.count
        vm.splitSelectedZone(axis: .horizontal)
        XCTAssertEqual(vm.draft.zones.count, initialZoneCount + 1)
        XCTAssertTrue(vm.canUndoDraftEdit)

        XCTAssertTrue(vm.undoDraftEdit())
        XCTAssertEqual(vm.draft.zones.count, initialZoneCount)
        XCTAssertTrue(vm.canRedoDraftEdit)

        XCTAssertTrue(vm.redoDraftEdit())
        XCTAssertEqual(vm.draft.zones.count, initialZoneCount + 1)

        // Magnetic detents snap near 0.50 and 0.25 unless bypassSnap (Option) is true.
        XCTAssertEqual(LayoutEditorViewModel.snappedDividerPosition(0.508), 0.5, accuracy: 1e-6)
        XCTAssertEqual(LayoutEditorViewModel.snappedDividerPosition(0.244), 0.25, accuracy: 1e-6)
        XCTAssertEqual(LayoutEditorViewModel.snappedDividerPosition(0.508, bypassSnap: true), 0.508, accuracy: 1e-6)

        // Shortcut symbol formatting for native macOS UI display.
        XCTAssertEqual(ShortcutValidator.displaySymbolString(for: "opt+cmd+1"), "⌥⌘1")
        XCTAssertEqual(ShortcutValidator.displaySymbolString(for: "ctrl+opt+left"), "⌃⌥←")
    }

    func testFirstRunWalkthroughComesBeforeGuidedSetupAndSkipCompletesOnboarding() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        XCTAssertFalse(state.library.config.preferences.hasCompletedEditorWalkthrough)
        XCTAssertFalse(state.library.config.preferences.hasCompletedGuidedOnboarding)

        // Starting first-run shows the walkthrough first, not Guided Setup.
        state.beginFirstRunSetup()
        XCTAssertTrue(state.isShowingEditorWalkthrough)
        XCTAssertFalse(state.isShowingGuidedSetupSheet)

        // Finishing the walkthrough hands off cleanly to Guided Setup.
        state.completeEditorWalkthrough(skipped: false)
        XCTAssertFalse(state.isShowingEditorWalkthrough)
        XCTAssertTrue(state.library.config.preferences.hasCompletedEditorWalkthrough)
        XCTAssertTrue(state.isShowingGuidedSetupSheet)

        // On a fresh install, skipping the walkthrough completes both flags without opening Guided Setup.
        let freshRoot = tempRoot.appendingPathComponent("fresh-skip", isDirectory: true)
        let freshState = AppState(configStore: CofferConfigStore(preferredRootURL: freshRoot), windowManager: fake)
        freshState.isShowingEditorWalkthrough = true
        freshState.completeEditorWalkthrough(skipped: true)
        XCTAssertFalse(freshState.isShowingEditorWalkthrough)
        XCTAssertFalse(freshState.isShowingGuidedSetupSheet)
        XCTAssertTrue(freshState.library.config.preferences.hasCompletedEditorWalkthrough)
        XCTAssertTrue(freshState.library.config.preferences.hasCompletedGuidedOnboarding)
    }

    func testConfirmPreflightAppliesSelectedAmbiguousWindowAndUndoRestoresPriorGeometry() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        var layout = SavedLayout.starterTwoColumn(
            id: "pair",
            name: "Pair",
            display: fake.displays[0].reference
        )
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"),
            toZone: "zone-left",
            in: &layout
        )
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.Terminal", displayName: "Terminal"),
            toZone: "zone-right",
            in: &layout
        )
        try state.saveLayout(layout)

        let originalSafariFrame = CGRect(x: 40, y: 60, width: 640, height: 480)
        let originalTerm2Frame = CGRect(x: 300, y: 180, width: 520, height: 390)

        fake.windows = [
            DiscoveredWindow(
                id: "safari-1",
                processIdentifier: 10,
                bundleIdentifier: "com.apple.Safari",
                appDisplayName: "Safari",
                disambiguationLabel: "Window 1",
                frame: originalSafariFrame,
                isFrontmostApp: true
            ),
            DiscoveredWindow(
                id: "term-1",
                processIdentifier: 20,
                bundleIdentifier: "com.apple.Terminal",
                appDisplayName: "Terminal",
                disambiguationLabel: "Window 1",
                frame: CGRect(x: 100, y: 100, width: 500, height: 400),
                isFrontmostApp: false
            ),
            DiscoveredWindow(
                id: "term-2",
                processIdentifier: 20,
                bundleIdentifier: "com.apple.Terminal",
                appDisplayName: "Terminal",
                disambiguationLabel: "Window 2",
                frame: originalTerm2Frame,
                isFrontmostApp: false
            ),
        ]

        state.beginApplyPreflight(for: layout)
        // User explicitly selects `term-2` for the right zone in preflight.
        state.selectAmbiguousWindowInPreflight(zoneID: "zone-right", windowID: "term-2")
        XCTAssertEqual(state.activePreflightPlan?.plannedMoveCount, 2)

        let applyReport = try XCTUnwrap(state.confirmAndExecutePreflight())
        XCTAssertEqual(applyReport.movedOutcomes.count, 2)
        XCTAssertTrue(state.canUndoLastApply)
        XCTAssertEqual(fake.movedFrames["safari-1"], CGRect(x: 0, y: 25, width: 756, height: 957))
        XCTAssertEqual(fake.movedFrames["term-2"], CGRect(x: 756, y: 25, width: 756, height: 957))

        // Undo restores exact pre-apply geometry for both windows and clears the single-step transaction.
        let undoReport = try XCTUnwrap(state.undoLastLayoutApplication())
        XCTAssertEqual(undoReport.restoredCount, 2)
        XCTAssertFalse(state.canUndoLastApply)
        XCTAssertEqual(fake.movedFrames["safari-1"], originalSafariFrame)
        XCTAssertEqual(fake.movedFrames["term-2"], originalTerm2Frame)
    }

    func testDisconnectedDisplayFallbackRemembersChoiceOnLayout() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        let disconnectedDisplay = DisplayReference(
            displayUUID: "missing-studio-display",
            localizedName: "Disconnected Studio Display",
            pixelWidth: 5120,
            pixelHeight: 2880,
            scaleFactor: 2.0
        )

        var layout = SavedLayout.starterTwoColumn(
            id: "desk",
            name: "Desk",
            display: disconnectedDisplay
        )
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"),
            toZone: "zone-left",
            in: &layout
        )
        try state.saveLayout(layout)

        fake.windows = [
            DiscoveredWindow(
                id: "safari-1",
                processIdentifier: 10,
                bundleIdentifier: "com.apple.Safari",
                appDisplayName: "Safari",
                disambiguationLabel: "Window 1",
                frame: CGRect(x: 40, y: 60, width: 640, height: 480),
                isFrontmostApp: true
            ),
        ]

        state.beginApplyPreflight(for: layout)
        XCTAssertNil(state.activePreflightPlan?.resolvedDisplay)

        // Choose connected Ultrawide as fallback and remember it.
        state.updatePreflightFallbackDisplay(fake.displays[1])
        state.setPreflightRememberFallback(true)
        _ = state.confirmAndExecutePreflight()

        // Next preflight resolves immediately via remembered fallback without asking again.
        let updatedLayout = try XCTUnwrap(state.layouts.first(where: { $0.id == "desk" }))
        XCTAssertEqual(updatedLayout.resolvedRememberedFallback(for: .regular), fake.displays[1].reference)
        state.beginApplyPreflight(for: updatedLayout)
        XCTAssertEqual(state.activePreflightPlan?.resolvedDisplay, fake.displays[1])
    }

    func testShortcutValidatorRejectsReservedAndDuplicateChords() {
        XCTAssertEqual(
            ShortcutValidator.validate(chord: "cmd+q", ownerName: "Coding"),
            .reservedSystemShortcut("cmd+q", reason: "Quit application")
        )
        XCTAssertEqual(
            ShortcutValidator.validate(chord: "k", ownerName: "Coding"),
            .missingModifierKey("k")
        )
        XCTAssertEqual(
            ShortcutValidator.validate(
                chord: "cmd+opt+1",
                ownerName: "Writing",
                existingBindings: [(owner: "Coding", chord: "opt+cmd+1")]
            ),
            .duplicateShortcut("opt+cmd+1", existingOwner: "Coding")
        )
        XCTAssertNil(
            ShortcutValidator.validate(
                chord: "opt+cmd+2",
                ownerName: "Writing",
                existingBindings: [(owner: "Coding", chord: "opt+cmd+1")]
            )
        )
    }

    func testApplyReflowsAdjacentZonesWhenLeftWindowEnforcesMinimumWidth() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let dell = ConnectedDisplay(
            reference: DisplayReference(
                displayUUID: "dell-2",
                localizedName: "DELL P2419H (2)",
                pixelWidth: 1920,
                pixelHeight: 1080,
                scaleFactor: 1.0
            ),
            usableFrame: CGRect(x: -3840, y: -68, width: 1920, height: 1050),
            fullFrame: CGRect(x: -3840, y: -98, width: 1920, height: 1080),
            appKitFrame: CGRect(x: -3840, y: 0, width: 1920, height: 1080)
        )
        fake.displays = [dell]
        let state = AppState(configStore: store, windowManager: fake)

        // Exact "tria" layout: Left (25% = 480px, OrbStack), Middle-Top (40% = 768px, Obsidian), Middle-Bottom (40% = 768px, Finder), Right (35% = 672px, Safari).
        let layout = SavedLayout(
            id: "tria",
            name: "tria",
            targetDisplay: dell.reference,
            zones: [
                LayoutZone(id: "zone-left", label: "Left", order: 0, rect: NormalizedRect(x: 0, y: 0, width: 0.25, height: 1)),
                LayoutZone(id: "zone-3", label: "Zone 3", order: 1, rect: NormalizedRect(x: 0.25, y: 0, width: 0.40, height: 0.5)),
                LayoutZone(id: "zone-4", label: "Zone 4", order: 2, rect: NormalizedRect(x: 0.25, y: 0.5, width: 0.40, height: 0.5)),
                LayoutZone(id: "zone-right", label: "Right", order: 3, rect: NormalizedRect(x: 0.65, y: 0, width: 0.35, height: 1)),
            ],
            assignments: [
                AppAssignment(zoneID: "zone-left", app: AssignedApp(bundleIdentifier: "dev.kdrag0n.MacVirt", displayName: "OrbStack")),
                AppAssignment(zoneID: "zone-3", app: AssignedApp(bundleIdentifier: "md.obsidian", displayName: "Obsidian")),
                AppAssignment(zoneID: "zone-4", app: AssignedApp(bundleIdentifier: "com.apple.finder", displayName: "Finder")),
                AppAssignment(zoneID: "zone-right", app: AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari")),
            ],
            createdAt: Date(),
            updatedAt: Date()
        )
        try state.saveLayout(layout)

        fake.windows = [
            DiscoveredWindow(id: "orb", processIdentifier: 1, bundleIdentifier: "dev.kdrag0n.MacVirt", appDisplayName: "OrbStack", disambiguationLabel: "OrbStack", frame: .zero, isFrontmostApp: false),
            DiscoveredWindow(id: "obs", processIdentifier: 2, bundleIdentifier: "md.obsidian", appDisplayName: "Obsidian", disambiguationLabel: "Obsidian", frame: .zero, isFrontmostApp: false),
            DiscoveredWindow(id: "fnd", processIdentifier: 3, bundleIdentifier: "com.apple.finder", appDisplayName: "Finder", disambiguationLabel: "Finder", frame: .zero, isFrontmostApp: false),
            DiscoveredWindow(id: "saf", processIdentifier: 4, bundleIdentifier: "com.apple.Safari", appDisplayName: "Safari", disambiguationLabel: "Safari", frame: .zero, isFrontmostApp: true),
        ]
        // OrbStack enforces a 600px minimum width (wider than the 480px 25% zone).
        fake.minimumWidthByWindowID["orb"] = 600

        _ = state.applyLayoutImmediately(layout)

        // OrbStack clamps to 600px (-3840 .. -3240); Obsidian and Finder automatically shift their left edge to -3240 with width 648 (-3240 .. -2592) so nothing overlaps!
        XCTAssertEqual(fake.movedFrames["orb"], CGRect(x: -3840, y: -68, width: 600, height: 1050))
        XCTAssertEqual(fake.movedFrames["obs"], CGRect(x: -3240, y: -68, width: 648, height: 525))
        XCTAssertEqual(fake.movedFrames["fnd"], CGRect(x: -3240, y: 457, width: 648, height: 525))
        XCTAssertEqual(fake.movedFrames["saf"], CGRect(x: -2592, y: -68, width: 672, height: 1050))
    }

    func testNeighborGrowsLeftWhenAWindowSnapsNarrowerThanItsZone() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)
        let display = fake.displays[0]

        let layout = SavedLayout(
            id: "gap",
            name: "gap",
            targetDisplay: display.reference,
            zones: [
                LayoutZone(id: "zone-left", label: "Left", order: 0, rect: NormalizedRect(x: 0, y: 0, width: 0.5, height: 1)),
                LayoutZone(id: "zone-right", label: "Right", order: 1, rect: NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 1)),
            ],
            assignments: [
                AppAssignment(zoneID: "zone-left", app: AssignedApp(bundleIdentifier: "com.apple.Terminal", displayName: "Terminal")),
                AppAssignment(zoneID: "zone-right", app: AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari")),
            ],
            createdAt: Date(),
            updatedAt: Date()
        )
        try state.saveLayout(layout)

        fake.windows = [
            DiscoveredWindow(id: "term", processIdentifier: 1, bundleIdentifier: "com.apple.Terminal", appDisplayName: "Terminal", disambiguationLabel: "Terminal", frame: .zero, isFrontmostApp: false),
            DiscoveredWindow(id: "saf", processIdentifier: 2, bundleIdentifier: "com.apple.Safari", appDisplayName: "Safari", disambiguationLabel: "Safari", frame: .zero, isFrontmostApp: true),
        ]
        let zoneWidth = display.usableFrame.width / 2
        let snapped = zoneWidth - 30
        fake.snappedWidthByWindowID["term"] = snapped

        _ = state.applyLayoutImmediately(layout)

        let term = try XCTUnwrap(fake.movedFrames["term"])
        let saf = try XCTUnwrap(fake.movedFrames["saf"])
        XCTAssertEqual(term.width, snapped, accuracy: 0.5)
        // No gap: Safari starts where Terminal actually ends, and still reaches the display's right edge.
        XCTAssertEqual(saf.minX, term.maxX, accuracy: 0.5)
        XCTAssertEqual(saf.maxX, display.usableFrame.maxX, accuracy: 0.5)
    }

    func testMinimizedWindowIsPickedUpAndResizedToMatchItsZone() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        var layout = SavedLayout.starterTwoColumn(
            id: "min-test",
            name: "Minimized Test",
            display: fake.displays[0].reference
        )
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "md.obsidian", displayName: "Obsidian"),
            toZone: "zone-left",
            in: &layout
        )
        try state.saveLayout(layout)

        // Obsidian's only window is minimized in the Dock (`isMinimized == true`).
        fake.windows = [
            DiscoveredWindow(
                id: "obs-min",
                processIdentifier: 77,
                bundleIdentifier: "md.obsidian",
                appDisplayName: "Obsidian",
                disambiguationLabel: "Vault (Minimized)",
                frame: CGRect(x: 0, y: 0, width: 800, height: 600),
                isFrontmostApp: false,
                isMinimized: true
            ),
        ]

        let report = try XCTUnwrap(state.applyLayoutImmediately(layout))
        XCTAssertEqual(report.movedOutcomes.count, 1)
        XCTAssertEqual(fake.movedFrames["obs-min"], CGRect(x: 0, y: 25, width: 756, height: 957))
    }

#if COFFER_AGENT
    func testMCPDispatcherInspectsTopologyTethersCompanionAndRestoresCheckpoint() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)
        let mcp = CofferMCPDispatcher(appState: state)

        let cursorFrame = CGRect(x: 100, y: 100, width: 1200, height: 800)
        let simFrame = CGRect(x: 200, y: 200, width: 400, height: 800)

        fake.windows = [
            DiscoveredWindow(
                id: "cursor-1",
                processIdentifier: 501,
                bundleIdentifier: "com.todesktop.230313mzl4w4u92",
                appDisplayName: "Cursor",
                disambiguationLabel: "Cursor",
                frame: cursorFrame,
                isFrontmostApp: true
            ),
            DiscoveredWindow(
                id: "sim-1",
                processIdentifier: 502,
                bundleIdentifier: "com.apple.iphonesimulator",
                appDisplayName: "Simulator",
                disambiguationLabel: "iPhone 16 Pro (Minimized)",
                frame: simFrame,
                isFrontmostApp: false,
                isMinimized: true
            ),
        ]

        // 1) Inspect live topology
        let topology = mcp.inspectDesktopTopology()
        XCTAssertEqual(topology.screens.count, 2)
        XCTAssertEqual(topology.minimizedAppsInDock, ["Simulator"])

        // 2) Tether Simulator (35% right) beside Cursor (65% left) on Cursor's active monitor
        let tetherReport = try XCTUnwrap(
            mcp.tetherCompanionWindow(
                anchorApp: AssignedApp(bundleIdentifier: "com.todesktop.230313mzl4w4u92", displayName: "Cursor"),
                companionApp: AssignedApp(bundleIdentifier: "com.apple.iphonesimulator", displayName: "Simulator"),
                companionOnRight: true,
                companionRatio: 0.35
            )
        )
        XCTAssertEqual(tetherReport.movedOutcomes.count, 2)
        XCTAssertEqual(fake.movedFrames["cursor-1"], CGRect(x: 0, y: 25, width: 983, height: 957))
        XCTAssertEqual(fake.movedFrames["sim-1"], CGRect(x: 983, y: 25, width: 529, height: 957))

        // 3) Restore checkpoint puts both windows back to their pre-tether frames
        let restoreReport = try XCTUnwrap(mcp.restoreCheckpoint())
        XCTAssertEqual(restoreReport.restoredCount, 2)
        XCTAssertEqual(fake.movedFrames["cursor-1"], cursorFrame)
        XCTAssertEqual(fake.movedFrames["sim-1"], simFrame)
    }
#endif

    func testWindowManagerBuildDoesNotRunAgentDeskURLs() throws {
        #if COFFER_AGENT
        throw XCTSkip("The CofferAgent scheme compiles the agent desk.")
        #else
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let state = AppState(configStore: store, windowManager: FakeWindowManager())
        XCTAssertFalse(CofferURLCommandRouter.handle(try commandURL("coffer://mcp/windows"), appState: state))
        XCTAssertFalse(CofferURLCommandRouter.handle(try commandURL("coffer://mcp/stage?apps=com.apple.mail"), appState: state))
        XCTAssertFalse(CofferURLCommandRouter.handle(try commandURL("coffer://mcp/tether?companion=com.apple.Safari"), appState: state))
        XCTAssertFalse(CofferURLCommandRouter.handle(try commandURL("coffer://mcp/airplay?apps=com.apple.Safari"), appState: state))
        XCTAssertTrue(CofferURLCommandRouter.handle(try commandURL("coffer://mcp/diagnose"), appState: state))
        // Nothing has been applied, so there is nothing to restore. The command reports that instead of claiming success.
        XCTAssertFalse(CofferURLCommandRouter.handle(try commandURL("coffer://mcp/restore"), appState: state))
        XCTAssertEqual(state.selectedQuickActionMessage, "Nothing to restore.")
        #endif
    }

    func testSpanningWorkspaceAppliesAcrossMultipleMonitorsAndUndoesAllInOneCall() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        let screen1 = fake.displays[0].reference // Built-in Display (0, 25, 1512, 957)
        let screen2 = fake.displays[1].reference // Ultrawide 34" (1512, 0, 3440, 1415)

        var layout = SavedLayout.starterTwoColumn(id: "rig", name: "Multi-Monitor Rig", display: screen1)
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"),
            toZone: "zone-left",
            in: &layout
        )
        layout.secondaryScreenSlices = [
            DisplayScreenSlice(
                display: screen2,
                zones: [
                    LayoutZone(id: "s2-full", label: "Ultrawide Full", order: 0, rect: .fullScreen),
                ],
                assignments: [
                    AppAssignment(
                        zoneID: "s2-full",
                        app: AssignedApp(bundleIdentifier: "md.obsidian", displayName: "Obsidian")
                    ),
                ]
            ),
        ]
        try state.saveLayout(layout)

        let initialSafari = CGRect(x: 50, y: 50, width: 600, height: 500)
        let initialObsidian = CGRect(x: 1600, y: 100, width: 800, height: 600)

        fake.windows = [
            DiscoveredWindow(id: "saf-1", processIdentifier: 10, bundleIdentifier: "com.apple.Safari", appDisplayName: "Safari", disambiguationLabel: "Safari", frame: initialSafari, isFrontmostApp: true),
            DiscoveredWindow(id: "obs-1", processIdentifier: 20, bundleIdentifier: "md.obsidian", appDisplayName: "Obsidian", disambiguationLabel: "Obsidian", frame: initialObsidian, isFrontmostApp: false),
        ]

        // Apply spans across both monitors in a single call
        let report = try XCTUnwrap(state.applyLayoutImmediately(layout))
        XCTAssertEqual(report.movedOutcomes.count, 2)
        XCTAssertEqual(fake.movedFrames["saf-1"], CGRect(x: 0, y: 25, width: 756, height: 957))
        XCTAssertEqual(fake.movedFrames["obs-1"], CGRect(x: 1512, y: 0, width: 3440, height: 1415))

        // Single Undo restores both monitors' windows
        let undoReport = try XCTUnwrap(state.undoLastLayoutApplication())
        XCTAssertEqual(undoReport.restoredCount, 2)
        XCTAssertEqual(fake.movedFrames["saf-1"], initialSafari)
        XCTAssertEqual(fake.movedFrames["obs-1"], initialObsidian)
    }

    func testCofferURLCommandRouterAppliesRotatesSnapsAndUndoes() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        var layout = SavedLayout.starterTwoColumn(id: "cli-test", name: "tria", display: fake.displays[0].reference)
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"),
            toZone: "zone-left",
            in: &layout
        )
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "md.obsidian", displayName: "Obsidian"),
            toZone: "zone-right",
            in: &layout
        )
        try state.saveLayout(layout)

        let origSafari = CGRect(x: 20, y: 40, width: 600, height: 500)
        let origObsidian = CGRect(x: 300, y: 120, width: 600, height: 500)

        fake.windows = [
            DiscoveredWindow(id: "s1", processIdentifier: 1, bundleIdentifier: "com.apple.Safari", appDisplayName: "Safari", disambiguationLabel: "Safari", frame: origSafari, isFrontmostApp: true),
            DiscoveredWindow(id: "o1", processIdentifier: 2, bundleIdentifier: "md.obsidian", appDisplayName: "Obsidian", disambiguationLabel: "Obsidian", frame: origObsidian, isFrontmostApp: false),
        ]
        fake.focusedWindow = fake.windows[0]

        XCTAssertFalse(CofferURLCommandRouter.handle(try XCTUnwrap(URL(string: "coffer://apply?name=tria&profile=work")), appState: state))
        XCTAssertNil(fake.movedFrames["s1"])

        // 1) coffer://apply?name=tria&profile=work
        XCTAssertTrue(CofferURLCommandRouter.handle(try commandURL("coffer://apply?name=tria&profile=work"), appState: state))
        XCTAssertEqual(state.activeSetupProfile, .work)
        XCTAssertEqual(fake.movedFrames["s1"], CGRect(x: 0, y: 25, width: 756, height: 957))
        XCTAssertEqual(fake.movedFrames["o1"], CGRect(x: 756, y: 25, width: 756, height: 957))

        // 2) coffer://rotate swaps Left (Safari) and Right (Obsidian) and re-applies
        XCTAssertTrue(CofferURLCommandRouter.handle(try commandURL("coffer://rotate"), appState: state))
        XCTAssertEqual(fake.movedFrames["o1"], CGRect(x: 0, y: 25, width: 756, height: 957))
        XCTAssertEqual(fake.movedFrames["s1"], CGRect(x: 756, y: 25, width: 756, height: 957))

        // 3) coffer://snap?placement=centered
        XCTAssertTrue(CofferURLCommandRouter.handle(try commandURL("coffer://snap?placement=centered"), appState: state))
        XCTAssertEqual(fake.movedFrames["s1"], CGRect(x: 302, y: 216, width: 907, height: 574))
    }

    func testFocusModeAndTimeScheduleRecommendAndTriggerLayoutWithAutoProfileSwitch() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        var workLayout = SavedLayout.starterTwoColumn(id: "work-rig", name: "Work Rig", display: fake.displays[1].reference)
        workLayout.focusSchedule = FocusScheduleRule(
            startHour: 9,
            endHour: 17,
            preferredSetupProfile: .work
        )
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"),
            toZone: "zone-left",
            in: &workLayout
        )

        var nightLayout = SavedLayout.starterTwoColumn(id: "night-rig", name: "Night Coding", display: fake.displays[0].reference)
        nightLayout.focusSchedule = FocusScheduleRule(
            startHour: 21,
            endHour: 3,
            preferredSetupProfile: .regular
        )
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "md.obsidian", displayName: "Obsidian"),
            toZone: "zone-left",
            in: &nightLayout
        )

        try state.saveLayout(workLayout)
        try state.saveLayout(nightLayout)

        fake.windows = [
            DiscoveredWindow(id: "s1", processIdentifier: 1, bundleIdentifier: "com.apple.Safari", appDisplayName: "Safari", disambiguationLabel: "Safari", frame: .zero, isFrontmostApp: true),
            DiscoveredWindow(id: "o1", processIdentifier: 2, bundleIdentifier: "md.obsidian", appDisplayName: "Obsidian", disambiguationLabel: "Obsidian", frame: .zero, isFrontmostApp: false),
        ]

        // 1) Time-of-day matching (including overnight 21:00 -> 03:00 window)
        XCTAssertEqual(state.recommendedLayout(forHour: 10)?.id, "work-rig")
        XCTAssertEqual(state.recommendedLayout(forHour: 23)?.id, "night-rig")
        XCTAssertEqual(state.recommendedLayout(forHour: 1)?.id, "night-rig")

        // 2) Applying via macOS Focus Filter switches SetupProfile to `.work` and applies `work-rig` on the Ultrawide display
        let report = state.applySystemFocusFilter(
            workspaceID: "work-rig",
            setupProfile: nil,
            shieldOtherDisplays: false,
            launchMissingApps: false
        )
        XCTAssertNotNil(report)
        XCTAssertEqual(state.activeSetupProfile, .work)
        XCTAssertEqual(fake.movedFrames["s1"], CGRect(x: 1512, y: 0, width: 1720, height: 1415))
    }

    func testMultiWindowRepoTitleHintMatchesDistinctWindowsOfSameAppAcrossZones() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        let cursor = AssignedApp(bundleIdentifier: "com.todesktop.230313mzl4w4u92", displayName: "Cursor")
        var layout = SavedLayout.starterTwoColumn(id: "dual-repo", name: "Dual Repo", display: fake.displays[0].reference)
        ZonePartitionEngine.assignApp(cursor, toZone: "zone-left", windowTitleHint: "door", in: &layout)
        ZonePartitionEngine.assignApp(cursor, toZone: "zone-right", windowTitleHint: "payments-api", in: &layout)
        try state.saveLayout(layout)

        fake.windows = [
            DiscoveredWindow(
                id: "cursor-payments",
                processIdentifier: 501,
                bundleIdentifier: "com.todesktop.230313mzl4w4u92",
                appDisplayName: "Cursor",
                disambiguationLabel: "main.go — payments-api (1200×800)",
                frame: CGRect(x: 100, y: 100, width: 1200, height: 800),
                isFrontmostApp: false
            ),
            DiscoveredWindow(
                id: "cursor-door",
                processIdentifier: 501,
                bundleIdentifier: "com.todesktop.230313mzl4w4u92",
                appDisplayName: "Cursor",
                disambiguationLabel: "AppState.swift — door (1200×800)",
                frame: CGRect(x: 200, y: 100, width: 1200, height: 800),
                isFrontmostApp: true
            ),
            DiscoveredWindow(
                id: "cursor-scratch",
                processIdentifier: 501,
                bundleIdentifier: "com.todesktop.230313mzl4w4u92",
                appDisplayName: "Cursor",
                disambiguationLabel: "scratchpad (900×700)",
                frame: CGRect(x: 300, y: 100, width: 900, height: 700),
                isFrontmostApp: false
            ),
        ]

        // Apply places `cursor-door` in the left zone and `cursor-payments` in the right zone without ambiguity or collision!
        let report = try XCTUnwrap(state.applyLayoutImmediately(layout))
        XCTAssertEqual(report.movedOutcomes.count, 2)
        XCTAssertEqual(fake.movedFrames["cursor-door"], CGRect(x: 0, y: 25, width: 756, height: 957))
        XCTAssertEqual(fake.movedFrames["cursor-payments"], CGRect(x: 756, y: 25, width: 756, height: 957))
        XCTAssertNil(fake.movedFrames["cursor-scratch"])
    }

    func testColdStartPreflightNeverLaunchesAndExplicitLaunchOpensConfiguredTargets() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        let cursor = AssignedApp(bundleIdentifier: "com.todesktop.230313mzl4w4u92", displayName: "Cursor")
        let safari = AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari")
        var layout = SavedLayout.starterTwoColumn(id: "cold-start", name: "Cold Start", display: fake.displays[0].reference)
        ZonePartitionEngine.assignApp(
            cursor,
            toZone: "zone-left",
            windowTitleHint: "door",
            launchTarget: "~/Projects/demo",
            in: &layout
        )
        ZonePartitionEngine.assignApp(
            safari,
            toZone: "zone-right",
            launchTarget: "http://localhost:3000",
            in: &layout
        )
        try state.saveLayout(layout)

        // Start with 0 open windows (post-reboot Monday morning state).
        fake.windows = []

        // 1) Building a preflight plan never launches anything; only apply and the explicit button do.
        state.beginApplyPreflight(for: layout)
        XCTAssertEqual(state.activePreflightPlan?.missingApps.count, 2)
        XCTAssertTrue(fake.launchedApps.isEmpty)

        // 2) Clicking "Launch Missing Apps" in preflight explicitly launches both apps with their configured repo/URL targets and refreshes the plan.
        let launched = state.launchMissingAppsInPreflight()
        XCTAssertEqual(launched, 2)
        XCTAssertEqual(fake.launchedApps.count, 2)
        XCTAssertEqual(fake.launchedApps[0].launchTarget, "~/Projects/demo")
        XCTAssertEqual(fake.launchedApps[1].launchTarget, "http://localhost:3000")
        XCTAssertEqual(state.activePreflightPlan?.plannedMoveCount, 2)

        let report = try XCTUnwrap(state.confirmAndExecutePreflight())
        XCTAssertEqual(report.movedOutcomes.count, 2)
    }

    func testApplyLaunchesMissingAppsAndPlacesThem() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)
        state.launchWaitTimeout = 2

        let safari = AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari")
        let notes = AssignedApp(bundleIdentifier: "com.apple.Notes", displayName: "Notes")
        var layout = SavedLayout.starterTwoColumn(id: "open-missing", name: "Open Missing", display: fake.displays[0].reference)
        ZonePartitionEngine.assignApp(safari, toZone: "zone-left", launchTarget: "http://localhost:3000", in: &layout)
        ZonePartitionEngine.assignApp(notes, toZone: "zone-right", in: &layout)
        try state.saveLayout(layout)

        // Notes is already open. Safari is closed.
        fake.windows = [
            DiscoveredWindow(id: "notes", processIdentifier: 5, bundleIdentifier: "com.apple.Notes", appDisplayName: "Notes", disambiguationLabel: "Notes", frame: .zero, isFrontmostApp: true),
        ]

        let report = try XCTUnwrap(state.applyLayoutImmediately(layout))

        XCTAssertEqual(fake.launchedApps.map(\.bundleIdentifier), ["com.apple.Safari"])
        XCTAssertEqual(fake.launchedApps.first?.launchTarget, "http://localhost:3000")
        XCTAssertEqual(report.movedOutcomes.count, 2)
        XCTAssertTrue(report.skippedMissingApps.isEmpty)
        XCTAssertNotNil(fake.movedFrames["notes"])
    }

    func testApplyCanSkipLaunchingMissingApps() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        var layout = SavedLayout.starterTwoColumn(id: "no-launch", name: "No Launch", display: fake.displays[0].reference)
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"),
            toZone: "zone-left",
            in: &layout
        )
        try state.saveLayout(layout)
        fake.windows = []

        _ = state.applyLayoutImmediately(layout, launchMissingApps: false)

        XCTAssertTrue(fake.launchedApps.isEmpty)
    }

    private func twoScreenSpanState(_ fake: FakeWindowManager) throws -> AppState {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let state = AppState(configStore: store, windowManager: fake)
        state.launchWaitTimeout = 2

        var left = SavedLayout.starterTwoColumn(id: "span-left", name: "Span Left", display: fake.displays[0].reference)
        ZonePartitionEngine.assignApp(AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"), toZone: "zone-left", in: &left)
        var right = SavedLayout.starterTwoColumn(id: "span-right", name: "Span Right", display: fake.displays[1].reference)
        ZonePartitionEngine.assignApp(AssignedApp(bundleIdentifier: "com.apple.Notes", displayName: "Notes"), toZone: "zone-left", in: &right)
        try state.saveLayout(left)
        try state.saveLayout(right)
        fake.windows = []
        return state
    }

    func testSpanAllOpensMissingAppsOnEveryScreen() throws {
        let fake = FakeWindowManager()
        let state = try twoScreenSpanState(fake)

        let report = try XCTUnwrap(state.applyAllScreensForActiveSetup())

        XCTAssertEqual(Set(fake.launchedApps.map(\.bundleIdentifier)), ["com.apple.Safari", "com.apple.Notes"])
        XCTAssertEqual(report.movedOutcomes.count, 2)
        XCTAssertTrue(report.skippedMissingApps.isEmpty)
    }

    func testSpanAllCanSkipLaunchingMissingApps() throws {
        let fake = FakeWindowManager()
        let state = try twoScreenSpanState(fake)

        let report = try XCTUnwrap(state.applyAllScreensForActiveSetup(launchMissingApps: false))

        XCTAssertTrue(fake.launchedApps.isEmpty)
        XCTAssertTrue(report.movedOutcomes.isEmpty)
    }

    func testSpanAllDoesNotRelaunchRunningApps() throws {
        let fake = FakeWindowManager()
        let state = try twoScreenSpanState(fake)
        fake.windows = [
            DiscoveredWindow(id: "notes", processIdentifier: 5, bundleIdentifier: "com.apple.Notes", appDisplayName: "Notes", disambiguationLabel: "Notes", frame: .zero, isFrontmostApp: true),
        ]

        _ = state.applyAllScreensForActiveSetup()

        XCTAssertEqual(fake.launchedApps.map(\.bundleIdentifier), ["com.apple.Safari"])
    }

    func testAllDisplaysPlanHonorsPinnedDefaultOverListOrderAndDoesNotHijackOtherScreen() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)
        state.launchWaitTimeout = 2

        var leftFirst = SavedLayout.starterTwoColumn(id: "left-first", name: "Left First", display: fake.displays[0].reference)
        ZonePartitionEngine.assignApp(AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"), toZone: "zone-left", in: &leftFirst)

        var leftSecond = SavedLayout.starterTwoColumn(id: "left-second", name: "Left Second", display: fake.displays[0].reference)
        ZonePartitionEngine.assignApp(AssignedApp(bundleIdentifier: "com.apple.Terminal", displayName: "Terminal"), toZone: "zone-left", in: &leftSecond)

        var rightOnly = SavedLayout.starterTwoColumn(id: "right-only", name: "Right Only", display: fake.displays[1].reference)
        ZonePartitionEngine.assignApp(AssignedApp(bundleIdentifier: "com.apple.Notes", displayName: "Notes"), toZone: "zone-left", in: &rightOnly)

        try state.saveLayout(leftFirst)
        try state.saveLayout(leftSecond)
        try state.saveLayout(rightOnly)
        fake.windows = []

        let defaultPlan = state.allDisplaysPlan()
        XCTAssertTrue(defaultPlan.isReadyForMultiDisplay)
        XCTAssertEqual(defaultPlan.coveredDisplayCount, 2)
        XCTAssertEqual(defaultPlan.assignments.first(where: { $0.display.id == fake.displays[0].id })?.layout.id, "left-first")
        XCTAssertEqual(defaultPlan.assignments.first(where: { $0.display.id == fake.displays[0].id })?.isPinnedDefault, false)
        XCTAssertEqual(defaultPlan.assignments.first(where: { $0.display.id == fake.displays[1].id })?.layout.id, "right-only")
        XCTAssertEqual(defaultPlan.assignments.first(where: { $0.display.id == fake.displays[1].id })?.isPinnedDefault, false)
        XCTAssertTrue(defaultPlan.singleLineMappingSummary.contains(fake.displays[0].reference.localizedName))
        XCTAssertTrue(defaultPlan.singleLineMappingSummary.contains(fake.displays[1].reference.localizedName))
        XCTAssertTrue(defaultPlan.singleLineMappingSummary.contains("Left First"))
        XCTAssertTrue(defaultPlan.singleLineMappingSummary.contains("Right Only"))

        state.togglePinnedAllDisplaysDefault(for: leftSecond)
        XCTAssertTrue(state.isPinnedAllDisplaysDefault(leftSecond))
        XCTAssertFalse(state.isPinnedAllDisplaysDefault(leftFirst))

        let pinnedPlan = state.allDisplaysPlan()
        XCTAssertEqual(pinnedPlan.coveredDisplayCount, 2)
        XCTAssertEqual(pinnedPlan.assignments.first(where: { $0.display.id == fake.displays[0].id })?.layout.id, "left-second")
        XCTAssertEqual(pinnedPlan.assignments.first(where: { $0.display.id == fake.displays[0].id })?.isPinnedDefault, true)
        XCTAssertEqual(pinnedPlan.assignments.first(where: { $0.display.id == fake.displays[1].id })?.layout.id, "right-only")
        XCTAssertEqual(pinnedPlan.assignments.first(where: { $0.display.id == fake.displays[1].id })?.isPinnedDefault, false)

        _ = try XCTUnwrap(state.applyAllScreensForActiveSetup())
        XCTAssertEqual(Set(fake.launchedApps.map(\.bundleIdentifier)), ["com.apple.Terminal", "com.apple.Notes"])

        state.setActiveSetupProfile(.work)
        XCTAssertFalse(state.isPinnedAllDisplaysDefault(leftSecond))

        let encodedPrefs = try JSONEncoder().encode(state.library.config.preferences)
        let decodedPrefs = try JSONDecoder().decode(CofferPreferences.self, from: encodedPrefs)
        XCTAssertEqual(decodedPrefs.defaultAllDisplaysLayoutIDs, state.library.config.preferences.defaultAllDisplaysLayoutIDs)

        let legacyJSON = Data(#"{"softFocusByDefault":false,"launchAtLogin":true,"activeSetupProfile":"work","hasCompletedGuidedOnboarding":true}"#.utf8)
        let legacyDecoded = try JSONDecoder().decode(CofferPreferences.self, from: legacyJSON)
        XCTAssertTrue(legacyDecoded.defaultAllDisplaysLayoutIDs.isEmpty)

        state.setActiveSetupProfile(.regular)
        state.selectLayout(id: "left-second")
        state.deleteSelectedLayout()
        XCTAssertFalse(state.library.config.preferences.defaultAllDisplaysLayoutIDs.values.contains("left-second"))
    }

    func testAllDisplaysPlanNotReadyWhenOnlyOneDisplayHasWorkspace() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        var single = SavedLayout.starterTwoColumn(id: "single-only", name: "Single Only", display: fake.displays[0].reference)
        ZonePartitionEngine.assignApp(AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"), toZone: "zone-left", in: &single)
        try state.saveLayout(single)

        let plan = state.allDisplaysPlan()
        XCTAssertFalse(plan.isReadyForMultiDisplay)
        XCTAssertEqual(plan.coveredDisplayCount, 1)
        XCTAssertEqual(plan.uncoveredDisplays.count, 1)
        XCTAssertTrue(plan.helpTooltip.contains("at least 2 connected displays"))
    }

    func testWorkspaceModesFilterVisibleLayoutsScopeApplyAllAndPersistCleanly() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)
        state.launchWaitTimeout = 2

        XCTAssertTrue(state.workspaceModes.isEmpty)
        XCTAssertNil(state.activeWorkspaceModeID)
        XCTAssertEqual(state.visibleLayouts, state.layouts)

        let work = try XCTUnwrap(state.createWorkspaceMode(name: "Work", colorName: "blue"))
        let personal = try XCTUnwrap(state.createWorkspaceMode(name: "Personal", colorName: "green"))
        XCTAssertEqual(state.workspaceModes.count, 2)

        var workLeft = SavedLayout.starterTwoColumn(id: "work-left", name: "Work Left", display: fake.displays[0].reference)
        workLeft.modeID = work.id
        ZonePartitionEngine.assignApp(AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"), toZone: "zone-left", in: &workLeft)

        var workRight = SavedLayout.starterTwoColumn(id: "work-right", name: "Work Right", display: fake.displays[1].reference)
        workRight.modeID = work.id
        ZonePartitionEngine.assignApp(AssignedApp(bundleIdentifier: "com.apple.Notes", displayName: "Notes"), toZone: "zone-left", in: &workRight)

        var personalLeft = SavedLayout.starterTwoColumn(id: "personal-left", name: "Personal Left", display: fake.displays[0].reference)
        personalLeft.modeID = personal.id
        ZonePartitionEngine.assignApp(AssignedApp(bundleIdentifier: "com.apple.Terminal", displayName: "Terminal"), toZone: "zone-left", in: &personalLeft)

        try state.saveLayout(personalLeft)
        try state.saveLayout(workLeft)
        try state.saveLayout(workRight)
        fake.windows = []

        state.setActiveWorkspaceMode(work.id)
        XCTAssertEqual(state.activeWorkspaceModeID, work.id)
        XCTAssertEqual(Set(state.visibleLayouts.map(\.id)), ["work-left", "work-right"])

        state.togglePinnedAllDisplaysDefault(for: workLeft)
        XCTAssertTrue(state.isPinnedAllDisplaysDefault(workLeft))
        XCTAssertTrue(state.library.config.preferences.defaultAllDisplaysLayoutIDs.keys.contains(where: { $0.contains("::mode:\(work.id)::") }))

        let workPlan = state.allDisplaysPlan()
        XCTAssertTrue(workPlan.isReadyForMultiDisplay)
        XCTAssertEqual(workPlan.activeModeName, "Work")
        XCTAssertEqual(Set(workPlan.chosenLayouts.map(\.id)), ["work-left", "work-right"])
        XCTAssertTrue(workPlan.helpTooltip.contains("Work"))

        _ = try XCTUnwrap(state.applyAllScreensForActiveSetup())
        XCTAssertEqual(Set(fake.launchedApps.map(\.bundleIdentifier)), ["com.apple.Safari", "com.apple.Notes"])

        state.createNewStarterLayout(name: "Work Extra")
        XCTAssertEqual(state.selectedLayout?.name, "Work Extra")
        XCTAssertEqual(state.selectedLayout?.modeID, work.id)

        let encodedPrefs = try JSONEncoder().encode(state.library.config.preferences)
        let decodedPrefs = try JSONDecoder().decode(CofferPreferences.self, from: encodedPrefs)
        XCTAssertEqual(decodedPrefs.workspaceModes, state.workspaceModes)
        XCTAssertEqual(decodedPrefs.activeWorkspaceModeID, work.id)

        let legacyJSON = Data(#"{"softFocusByDefault":true,"launchAtLogin":false,"activeSetupProfile":"regular","hasCompletedGuidedOnboarding":true}"#.utf8)
        let legacyDecoded = try JSONDecoder().decode(CofferPreferences.self, from: legacyJSON)
        XCTAssertTrue(legacyDecoded.workspaceModes.isEmpty)
        XCTAssertNil(legacyDecoded.activeWorkspaceModeID)

        state.deleteWorkspaceMode(id: work.id)
        XCTAssertNil(state.activeWorkspaceModeID)
        XCTAssertFalse(state.workspaceModes.contains(where: { $0.id == work.id }))
        XCTAssertTrue(state.layouts.contains(where: { $0.id == "work-left" && $0.modeID == nil }))
        XCTAssertTrue(state.layouts.contains(where: { $0.id == "work-right" && $0.modeID == nil }))
        XCTAssertFalse(state.library.config.preferences.defaultAllDisplaysLayoutIDs.keys.contains(where: { $0.contains("::mode:\(work.id)::") }))
    }

    func testApplicationShouldHandleReopenOpensEditor() {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let state = AppState(configStore: store, windowManager: FakeWindowManager())
        let delegate = CofferAppDelegate(appState: state)

        XCTAssertFalse(state.isEditorOpen)
        let handled = delegate.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: false)

        XCTAssertTrue(handled)
        XCTAssertTrue(state.isEditorOpen)
    }

    func testReleaseUpdateCheckerVersionComparisonParsingAndThrottle() throws {
        // 1. Semantic version comparisons.
        XCTAssertTrue(ReleaseUpdateChecker.isNewerVersion("0.2.0", than: "0.1.0"))
        XCTAssertTrue(ReleaseUpdateChecker.isNewerVersion("v0.10.0", than: "0.2.0"))
        XCTAssertTrue(ReleaseUpdateChecker.isNewerVersion("1.0.0", than: "0.9.9"))
        XCTAssertFalse(ReleaseUpdateChecker.isNewerVersion("0.2", than: "0.2.0"))
        XCTAssertFalse(ReleaseUpdateChecker.isNewerVersion("0.1.0", than: "0.1.0"))
        XCTAssertFalse(ReleaseUpdateChecker.isNewerVersion("0.1.0", than: "0.2.0"))
        XCTAssertTrue(ReleaseUpdateChecker.isNewerVersion("0.2.0", than: "0.2.0-beta.1"))
        XCTAssertFalse(ReleaseUpdateChecker.isNewerVersion("0.2.0-beta.1", than: "0.2.0"))
        XCTAssertFalse(ReleaseUpdateChecker.isNewerVersion("not-a-version", than: "0.1.0"))

        // 2a. Valid newer GitHub release JSON with .dmg asset.
        let newerJSON = Data("""
        {
          "tag_name": "v0.2.0",
          "html_url": "https://github.com/machugram/coffer/releases/tag/v0.2.0",
          "draft": false,
          "prerelease": false,
          "assets": [
            {
              "name": "Coffer.dmg",
              "browser_download_url": "https://github.com/machugram/coffer/releases/download/v0.2.0/Coffer.dmg"
            }
          ]
        }
        """.utf8)
        let parsed = try XCTUnwrap(ReleaseUpdateChecker.parseLatestRelease(from: newerJSON, currentVersion: "0.1.0"))
        XCTAssertEqual(parsed.version, "0.2.0")
        XCTAssertEqual(parsed.displayTag, "v0.2.0")
        XCTAssertEqual(parsed.releaseURL.absoluteString, "https://github.com/machugram/coffer/releases/tag/v0.2.0")
        XCTAssertEqual(parsed.downloadURL?.absoluteString, "https://github.com/machugram/coffer/releases/download/v0.2.0/Coffer.dmg")

        // 2b. Same or older version returns nil.
        XCTAssertNil(try ReleaseUpdateChecker.parseLatestRelease(from: newerJSON, currentVersion: "0.2.0"))
        XCTAssertNil(try ReleaseUpdateChecker.parseLatestRelease(from: newerJSON, currentVersion: "0.3.0"))

        // 2c. Draft and prerelease payloads are ignored.
        let draftJSON = Data(#"{"tag_name":"v0.2.0","html_url":"https://github.com/machugram/coffer/releases/tag/v0.2.0","draft":true,"prerelease":false}"#.utf8)
        XCTAssertNil(try ReleaseUpdateChecker.parseLatestRelease(from: draftJSON, currentVersion: "0.1.0"))

        let prereleaseJSON = Data(#"{"tag_name":"v0.2.0","html_url":"https://github.com/machugram/coffer/releases/tag/v0.2.0","draft":false,"prerelease":true}"#.utf8)
        XCTAssertNil(try ReleaseUpdateChecker.parseLatestRelease(from: prereleaseJSON, currentVersion: "0.1.0"))

        // 2d. Non-HTTPS html_url falls back safely to ProductIdentity.releasesPageURL.
        let insecureURLJSON = Data(#"{"tag_name":"v0.2.0","html_url":"http://example.com/evil","draft":false,"prerelease":false}"#.utf8)
        let safeFallback = try XCTUnwrap(ReleaseUpdateChecker.parseLatestRelease(from: insecureURLJSON, currentVersion: "0.1.0"))
        XCTAssertEqual(safeFallback.releaseURL, ProductIdentity.releasesPageURL)

        // 3. Automatic check throttling (nil -> true, 1h -> false, 25h -> true).
        let now = Date()
        XCTAssertTrue(ReleaseUpdateChecker.shouldPerformAutomaticCheck(lastCheck: nil, now: now))
        XCTAssertFalse(ReleaseUpdateChecker.shouldPerformAutomaticCheck(lastCheck: now.addingTimeInterval(-3600), now: now))
        XCTAssertTrue(ReleaseUpdateChecker.shouldPerformAutomaticCheck(lastCheck: now.addingTimeInterval(-25 * 3600), now: now))
    }

    func testMCPDiagnoseLayoutFitAndSnapshotAndCodify() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let dell = ConnectedDisplay(
            reference: DisplayReference(
                displayUUID: "dell-1080p",
                localizedName: "DELL P2419H",
                pixelWidth: 1920,
                pixelHeight: 1080,
                scaleFactor: 1.0
            ),
            usableFrame: CGRect(x: 0, y: 0, width: 1920, height: 1050),
            fullFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            appKitFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080)
        )
        fake.displays = [dell]
        let state = AppState(configStore: store, windowManager: fake)
        let mcp = CofferMCPDispatcher(appState: state)

        // 1) Diagnose a 25% (480px) zone assigned to OrbStack (600px min-width) on a 1920px display.
        var tightLayout = SavedLayout.starterTwoColumn(id: "tight", name: "Tight", display: dell.reference)
        tightLayout.zones = [
            LayoutZone(id: "zone-left", label: "Left", order: 0, rect: NormalizedRect(x: 0, y: 0, width: 0.25, height: 1)),
            LayoutZone(id: "zone-right", label: "Right", order: 1, rect: NormalizedRect(x: 0.25, y: 0, width: 0.75, height: 1)),
        ]
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "dev.kdrag0n.MacVirt", displayName: "OrbStack"),
            toZone: "zone-left",
            in: &tightLayout
        )

        let diagnosis = mcp.diagnoseLayoutFit(for: tightLayout)
        XCTAssertTrue(diagnosis.isGaplessValid)
        XCTAssertEqual(diagnosis.issues.count, 1)
        XCTAssertEqual(diagnosis.issues[0].plannedWidthPx, 480)
        XCTAssertEqual(diagnosis.issues[0].actualClampedWidthPx, 600)
        XCTAssertEqual(diagnosis.issues[0].recommendedNormalizedWidth, 0.32, accuracy: 0.01)

        // 2) Snapshot and codify live windows into ~/.config/coffer/layouts/agent-rig.json
        fake.windows = [
            DiscoveredWindow(
                id: "c1",
                processIdentifier: 10,
                bundleIdentifier: "com.todesktop.230313mzl4w4u92",
                appDisplayName: "Cursor",
                disambiguationLabel: "Cursor",
                frame: CGRect(x: 0, y: 0, width: 1150, height: 1050),
                isFrontmostApp: true
            ),
            DiscoveredWindow(
                id: "s1",
                processIdentifier: 20,
                bundleIdentifier: "com.apple.Safari",
                appDisplayName: "Safari",
                disambiguationLabel: "Safari",
                frame: CGRect(x: 1150, y: 0, width: 770, height: 1050),
                isFrontmostApp: false
            ),
        ]

        let codified = try XCTUnwrap(mcp.snapshotAndCodify(name: "Agent Rig", profile: .work))
        XCTAssertEqual(codified.id, "agent-rig")
        XCTAssertNoThrow(try LayoutValidator.validate(codified))
        XCTAssertTrue(state.layouts.contains(where: { $0.id == "agent-rig" }))

        // 3) Verify coffer://mcp/diagnose URL route
        XCTAssertTrue(CofferURLCommandRouter.handle(try commandURL("coffer://mcp/diagnose?name=Agent%20Rig"), appState: state))
    }

    func testAirPlayTVDisplayResolutionAdaptationAndMCPProjectToAirPlayTV() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()

        let builtIn = ConnectedDisplay(
            reference: DisplayReference(
                displayUUID: "builtin-uuid",
                localizedName: "Built-in Retina Display",
                pixelWidth: 3024,
                pixelHeight: 1964,
                scaleFactor: 2.0
            ),
            usableFrame: CGRect(x: 0, y: 25, width: 1512, height: 957),
            fullFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            appKitFrame: CGRect(x: 0, y: 0, width: 1512, height: 982)
        )
        // Session 1: Living Room Apple TV connected at 1080p (`1920×1080`, ephemeral UUID `airplay-session-1`).
        let airplay1080p = ConnectedDisplay(
            reference: DisplayReference(
                displayUUID: "airplay-session-1",
                localizedName: "Living Room Apple TV",
                pixelWidth: 1920,
                pixelHeight: 1080,
                scaleFactor: 1.0
            ),
            usableFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
            fullFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
            appKitFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        )
        fake.displays = [builtIn, airplay1080p]

        let state = AppState(configStore: store, windowManager: fake)

        XCTAssertTrue(airplay1080p.reference.isAirPlayOrWireless)
        XCTAssertFalse(builtIn.reference.isAirPlayOrWireless)

        // Save a layout targeting the 1080p Apple TV.
        var tvLayout = SavedLayout.starterTwoColumn(
            id: "tv-wall",
            name: "TV Wall",
            display: airplay1080p.reference
        )
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"),
            toZone: "zone-left",
            in: &tvLayout
        )
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.iphonesimulator", displayName: "Simulator"),
            toZone: "zone-right",
            in: &tvLayout
        )
        try state.saveLayout(tvLayout)

        // Session 2: User reconnects to Living Room Apple TV over Wi-Fi; macOS assigns a new session UUID (`airplay-session-2`)
        // and negotiates a 720p stream (`1280×720`).
        let airplay720p = ConnectedDisplay(
            reference: DisplayReference(
                displayUUID: "airplay-session-2",
                localizedName: "Living Room Apple TV",
                pixelWidth: 1280,
                pixelHeight: 720,
                scaleFactor: 1.0
            ),
            usableFrame: CGRect(x: 1512, y: 0, width: 1280, height: 720),
            fullFrame: CGRect(x: 1512, y: 0, width: 1280, height: 720),
            appKitFrame: CGRect(x: 1512, y: 0, width: 1280, height: 720)
        )
        fake.displays = [builtIn, airplay720p]
        state.syncConnectedDisplays()

        #if COFFER_AGENT
        let mcp = CofferMCPDispatcher(appState: state)
        let origCursor = CGRect(x: 40, y: 60, width: 1200, height: 850)
        let origSafari = CGRect(x: 120, y: 90, width: 900, height: 700)
        let origSimulator = CGRect(x: 200, y: 120, width: 400, height: 800)

        fake.windows = [
            DiscoveredWindow(id: "cur-1", processIdentifier: 1, bundleIdentifier: "com.todesktop.230313mzl4w4u92", appDisplayName: "Cursor", disambiguationLabel: "Cursor", frame: origCursor, isFrontmostApp: true),
            DiscoveredWindow(id: "saf-1", processIdentifier: 2, bundleIdentifier: "com.apple.Safari", appDisplayName: "Safari", disambiguationLabel: "Safari", frame: origSafari, isFrontmostApp: false),
            DiscoveredWindow(id: "sim-1", processIdentifier: 3, bundleIdentifier: "com.apple.iphonesimulator", appDisplayName: "Simulator", disambiguationLabel: "Simulator (Minimized)", frame: origSimulator, isFrontmostApp: false, isMinimized: true),
        ]

        let topology = mcp.inspectDesktopTopology()
        XCTAssertEqual(topology.screens.count, 2)
        XCTAssertEqual(topology.screens[1].localizedName, "Living Room Apple TV")
        XCTAssertTrue(topology.screens[1].isAirPlayOrWireless)

        XCTAssertTrue(
            CofferURLCommandRouter.handle(
                try commandURL("coffer://mcp/airplay?name=TV%20Demo&apps=com.apple.Safari,com.apple.iphonesimulator&ratio=0.5"),
                appState: state
            )
        )
        XCTAssertNil(fake.movedFrames["cur-1"])
        XCTAssertEqual(fake.movedFrames["saf-1"], CGRect(x: 1512, y: 0, width: 640, height: 720))
        XCTAssertEqual(fake.movedFrames["sim-1"], CGRect(x: 2152, y: 0, width: 640, height: 720))

        let undoReport = try XCTUnwrap(mcp.restoreCheckpoint())
        XCTAssertEqual(undoReport.restoredCount, 2)
        XCTAssertEqual(fake.movedFrames["saf-1"], origSafari)
        XCTAssertEqual(fake.movedFrames["sim-1"], origSimulator)
        #endif
    }

    func testSoftFocusRaisesOnlyMatchedZoneWindowsWithoutOrderingUnplacedSiblingWindows() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        let iterm = AssignedApp(bundleIdentifier: "com.googlecode.iterm2", displayName: "iTerm2")
        let terminal = AssignedApp(bundleIdentifier: "com.apple.Terminal", displayName: "Terminal")

        var layout = SavedLayout.starterTwoColumn(id: "trial-soft-focus", name: "trial", display: fake.displays[0].reference)
        layout.softFocus = true
        ZonePartitionEngine.assignApp(iterm, toZone: "zone-left", in: &layout)
        ZonePartitionEngine.assignApp(terminal, toZone: "zone-right", in: &layout)
        try state.saveLayout(layout)

        fake.windows = [
            DiscoveredWindow(
                id: "iterm-primary",
                processIdentifier: 80643,
                bundleIdentifier: "com.googlecode.iterm2",
                appDisplayName: "iTerm2",
                disambiguationLabel: "iTerm2 — main (1248×525)",
                frame: CGRect(x: 0, y: 25, width: 1248, height: 525),
                isFrontmostApp: true
            ),
            DiscoveredWindow(
                id: "iterm-sibling-bg",
                processIdentifier: 80643,
                bundleIdentifier: "com.googlecode.iterm2",
                appDisplayName: "iTerm2",
                disambiguationLabel: "iTerm2 — scratch (700×525)",
                frame: CGRect(x: 0, y: 25, width: 700, height: 525),
                isFrontmostApp: false
            ),
            DiscoveredWindow(
                id: "term-primary",
                processIdentifier: 85867,
                bundleIdentifier: "com.apple.Terminal",
                appDisplayName: "Terminal",
                disambiguationLabel: "Terminal — work (1245×519)",
                frame: CGRect(x: 100, y: 100, width: 1245, height: 519),
                isFrontmostApp: false
            ),
            DiscoveredWindow(
                id: "term-other-space",
                processIdentifier: 85867,
                bundleIdentifier: "com.apple.Terminal",
                appDisplayName: "Terminal",
                disambiguationLabel: "Terminal — laptop (580×421)",
                frame: CGRect(x: 64, y: 396, width: 580, height: 421),
                isFrontmostApp: false
            ),
        ]

        let report = try XCTUnwrap(state.applyLayoutImmediately(layout))
        XCTAssertEqual(report.movedOutcomes.count, 2)
        XCTAssertEqual(fake.raisedWindowIDs, ["iterm-primary", "term-primary"])
        XCTAssertFalse(fake.raisedWindowIDs.contains("iterm-sibling-bg"))
        XCTAssertFalse(fake.raisedWindowIDs.contains("term-other-space"))
        XCTAssertTrue(fake.broughtToFrontPIDs.isEmpty)
    }

    func testGlobalHotkeyPlanRegistersEditorUndoBlockAndLayoutChordsWithoutDuplicates() {
        var layout = SavedLayout.starterTwoColumn(id: "coding", name: "Coding")
        layout.shortcut = KeyboardShortcutBinding(chord: "opt+cmd+1")
        var duplicate = SavedLayout.starterTwoColumn(id: "other", name: "Other")
        duplicate.shortcut = KeyboardShortcutBinding(chord: "opt+cmd+d")
        let snapshot = CofferLibrarySnapshot(
            config: CofferConfig(),
            layouts: [layout, duplicate],
            rootURL: tempRoot,
            isUsingFallbackLocation: true
        )

        let items = GlobalHotkeyPlan.items(for: snapshot)
        XCTAssertEqual(
            items.map(\.kind),
            [.toggleEditor, .undo, .toggleScreenBlocking]
                + QuickPlacement.allCases.map { .snap($0) }
                + [.applyLayout("coding")]
        )
        XCTAssertEqual(items.map { ShortcutValidator.normalize($0.chord) }, [
            "opt+cmd+d", "opt+cmd+z", "opt+cmd+b",
        ] + QuickPlacement.allCases.map(\.chord) + [
            "opt+cmd+1",
        ])

        let editor = HotkeyChordParser.spec(for: "opt+cmd+d")
        XCTAssertEqual(editor?.keyCode, 0x02)
        XCTAssertEqual(editor?.modifiers, HotkeyChordParser.option | HotkeyChordParser.command)
        XCTAssertEqual(HotkeyChordParser.spec(for: "opt+cmd+z")?.keyCode, 0x06)
        XCTAssertNil(HotkeyChordParser.spec(for: "not-a-chord"))
    }

    func testSharedMultiMonitorSpanningLayoutResolvesEachSliceByRoleWithoutCollapsing() throws {
        let fake = FakeWindowManager()
        let bobMain = ConnectedDisplay(
            reference: DisplayReference(displayUUID: "bob-main", localizedName: "MacBook Pro", pixelWidth: 3024, pixelHeight: 1964, scaleFactor: 2.0),
            usableFrame: CGRect(x: 0, y: 25, width: 1512, height: 957),
            fullFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            appKitFrame: CGRect(x: 0, y: 0, width: 1512, height: 982)
        )
        let bobRight = ConnectedDisplay(
            reference: DisplayReference(displayUUID: "bob-right", localizedName: "LG 4K", pixelWidth: 3840, pixelHeight: 2160, scaleFactor: 2.0),
            usableFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1055),
            fullFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
            appKitFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        )
        fake.displays = [bobMain, bobRight]
        fake.windows = [
            DiscoveredWindow(id: "safari-1", processIdentifier: 1, bundleIdentifier: "com.apple.Safari", appDisplayName: "Safari", disambiguationLabel: "Safari", frame: .zero, isFrontmostApp: true),
            DiscoveredWindow(id: "notes-1", processIdentifier: 2, bundleIdentifier: "com.apple.Notes", appDisplayName: "Notes", disambiguationLabel: "Notes", frame: .zero, isFrontmostApp: false),
        ]

        let aliceMainRef = DisplayReference(displayUUID: "alice-main", localizedName: "Alice Mac", pixelWidth: 2560, pixelHeight: 1600, scaleFactor: 2.0, role: .main)
        let aliceRightRef = DisplayReference(displayUUID: "alice-right", localizedName: "Alice Studio", pixelWidth: 5120, pixelHeight: 2880, scaleFactor: 2.0, role: .right(1))

        var sharedLayout = SavedLayout.starterTwoColumn(id: "shared-span", name: "Shared Span", display: aliceMainRef)
        // Parent remembered fallback should NOT hijack secondary slices.
        sharedLayout.rememberedDisplayFallback = bobMain.reference
        ZonePartitionEngine.assignApp(AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"), toZone: "zone-left", in: &sharedLayout)
        sharedLayout.secondaryScreenSlices = [
            DisplayScreenSlice(
                display: aliceRightRef,
                zones: [LayoutZone(id: "right-full", label: "Notes", order: 0, rect: .fullScreen)],
                assignments: [AppAssignment(zoneID: "right-full", app: AssignedApp(bundleIdentifier: "com.apple.Notes", displayName: "Notes"))]
            ),
        ]

        let report = LayoutApplyCoordinator.executeSpanningLayouts(
            [sharedLayout],
            profile: .regular,
            defaultSoftFocus: false,
            windowManager: fake
        )

        XCTAssertTrue(report.failedOutcomes.isEmpty)
        XCTAssertEqual(fake.movedFrames["safari-1"], CGRect(x: 0, y: 25, width: 756, height: 957))
        XCTAssertEqual(fake.movedFrames["notes-1"], CGRect(x: 1512, y: 0, width: 1920, height: 1055))
    }

    func testSharedThreeScreenLayoutOnTwoScreenDeskReportsUnavailableForExtraSlice() throws {
        let fake = FakeWindowManager()
        let bobMain = ConnectedDisplay(
            reference: DisplayReference(displayUUID: "bob-main", localizedName: "MacBook Pro", pixelWidth: 3024, pixelHeight: 1964, scaleFactor: 2.0),
            usableFrame: CGRect(x: 0, y: 25, width: 1512, height: 957),
            fullFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            appKitFrame: CGRect(x: 0, y: 0, width: 1512, height: 982)
        )
        let bobLeft = ConnectedDisplay(
            reference: DisplayReference(displayUUID: "bob-left", localizedName: "Dell", pixelWidth: 1920, pixelHeight: 1080, scaleFactor: 1.0),
            usableFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1055),
            fullFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
            appKitFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        )
        fake.displays = [bobMain, bobLeft]
        fake.windows = [
            DiscoveredWindow(id: "safari-1", processIdentifier: 1, bundleIdentifier: "com.apple.Safari", appDisplayName: "Safari", disambiguationLabel: "Safari", frame: .zero, isFrontmostApp: true),
            DiscoveredWindow(id: "notes-1", processIdentifier: 2, bundleIdentifier: "com.apple.Notes", appDisplayName: "Notes", disambiguationLabel: "Notes", frame: .zero, isFrontmostApp: false),
            DiscoveredWindow(id: "term-1", processIdentifier: 3, bundleIdentifier: "com.apple.Terminal", appDisplayName: "Terminal", disambiguationLabel: "Terminal", frame: .zero, isFrontmostApp: false),
        ]

        let aliceMainRef = DisplayReference(displayUUID: "a-m", localizedName: "Alice Main", pixelWidth: 2560, pixelHeight: 1600, scaleFactor: 2.0, role: .main)
        let aliceLeft1Ref = DisplayReference(displayUUID: "a-l1", localizedName: "Alice Left 1", pixelWidth: 1920, pixelHeight: 1080, scaleFactor: 1.0, role: .left(1))
        let aliceLeft2Ref = DisplayReference(displayUUID: "a-l2", localizedName: "Alice Left 2", pixelWidth: 1920, pixelHeight: 1080, scaleFactor: 1.0, role: .left(2))

        var threeScreenLayout = SavedLayout(
            id: "three-screen",
            name: "Three Screen",
            targetDisplay: aliceMainRef,
            zones: [LayoutZone(id: "m-full", label: "Main", order: 0, rect: .fullScreen)],
            assignments: [AppAssignment(zoneID: "m-full", app: AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"))],
            createdAt: Date(),
            updatedAt: Date()
        )
        threeScreenLayout.secondaryScreenSlices = [
            DisplayScreenSlice(
                display: aliceLeft1Ref,
                zones: [LayoutZone(id: "l1-full", label: "Left 1", order: 0, rect: .fullScreen)],
                assignments: [AppAssignment(zoneID: "l1-full", app: AssignedApp(bundleIdentifier: "com.apple.Notes", displayName: "Notes"))]
            ),
            DisplayScreenSlice(
                display: aliceLeft2Ref,
                zones: [LayoutZone(id: "l2-full", label: "Left 2", order: 0, rect: .fullScreen)],
                assignments: [AppAssignment(zoneID: "l2-full", app: AssignedApp(bundleIdentifier: "com.apple.Terminal", displayName: "Terminal"))]
            ),
        ]

        let report = LayoutApplyCoordinator.executeSpanningLayouts(
            [threeScreenLayout],
            profile: .regular,
            defaultSoftFocus: false,
            windowManager: fake
        )

        XCTAssertEqual(fake.movedFrames["safari-1"], CGRect(x: 0, y: 25, width: 1512, height: 957))
        XCTAssertEqual(fake.movedFrames["notes-1"], CGRect(x: -1920, y: 0, width: 1920, height: 1055))
        XCTAssertNil(fake.movedFrames["term-1"])
        XCTAssertEqual(report.failedOutcomes, [.displayUnavailable(aliceLeft2Ref)])
    }

    func testEditorViewModelResolvesSharedRoleWithoutUnpluggedWarning() throws {
        let bobMain = ConnectedDisplay(
            reference: DisplayReference(displayUUID: "bob-main", localizedName: "MacBook Pro", pixelWidth: 3024, pixelHeight: 1964, scaleFactor: 2.0),
            usableFrame: CGRect(x: 0, y: 25, width: 1512, height: 957),
            fullFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            appKitFrame: CGRect(x: 0, y: 0, width: 1512, height: 982)
        )
        let bobRight = ConnectedDisplay(
            reference: DisplayReference(displayUUID: "bob-right", localizedName: "Dell 4K", pixelWidth: 3840, pixelHeight: 2160, scaleFactor: 2.0),
            usableFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1055),
            fullFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
            appKitFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        )
        let aliceRight = DisplayReference(
            displayUUID: "alice-studio",
            localizedName: "Studio Display",
            pixelWidth: 5120,
            pixelHeight: 2880,
            scaleFactor: 2.0,
            role: .right(1)
        )
        let shared = SavedLayout.starterTwoColumn(id: "shared-ed", name: "Shared Editor", display: aliceRight)

        let editor = LayoutEditorViewModel(initialLayout: shared)
        editor.updateConnectedDisplays([bobMain, bobRight])

        XCTAssertEqual(editor.currentSetupDisplay, bobRight.reference)
        XCTAssertEqual(editor.currentSetupDisplay.localizedName, "Dell 4K")
        XCTAssertNil(editor.unpluggedTargetDisplayForActiveProfile)
        XCTAssertEqual(editor.resolvedDisplayMatchMethodForActiveProfile, .role)
        XCTAssertNotNil(editor.roleMatchedDisplayNoticeForActiveProfile)
    }

    func testReflowWithWindowGapPreservesGapBetweenClampedAndAdjacentZones() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let dell = ConnectedDisplay(
            reference: DisplayReference(displayUUID: "dell-gap", localizedName: "Dell", pixelWidth: 1920, pixelHeight: 1080, scaleFactor: 1.0),
            usableFrame: CGRect(x: 0, y: 0, width: 1920, height: 1050),
            fullFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            appKitFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080)
        )
        fake.displays = [dell]
        let state = AppState(configStore: store, windowManager: fake)

        var layout = SavedLayout(
            id: "gapped-reflow",
            name: "Gapped Reflow",
            targetDisplay: dell.reference,
            windowGapPoints: 12,
            zones: [
                LayoutZone(id: "left", label: "Left", order: 0, rect: NormalizedRect(x: 0, y: 0, width: 0.25, height: 1)),
                LayoutZone(id: "right", label: "Right", order: 1, rect: NormalizedRect(x: 0.25, y: 0, width: 0.75, height: 1)),
            ],
            assignments: [
                AppAssignment(zoneID: "left", app: AssignedApp(bundleIdentifier: "dev.kdrag0n.MacVirt", displayName: "OrbStack")),
                AppAssignment(zoneID: "right", app: AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari")),
            ],
            createdAt: Date(),
            updatedAt: Date()
        )
        layout.windowGapPoints = 12
        try state.saveLayout(layout)

        fake.windows = [
            DiscoveredWindow(id: "orb", processIdentifier: 1, bundleIdentifier: "dev.kdrag0n.MacVirt", appDisplayName: "OrbStack", disambiguationLabel: "OrbStack", frame: .zero, isFrontmostApp: false),
            DiscoveredWindow(id: "saf", processIdentifier: 2, bundleIdentifier: "com.apple.Safari", appDisplayName: "Safari", disambiguationLabel: "Safari", frame: .zero, isFrontmostApp: true),
        ]
        fake.minimumWidthByWindowID["orb"] = 600

        _ = state.applyLayoutImmediately(layout)

        let orbFrame = try XCTUnwrap(fake.movedFrames["orb"])
        let safFrame = try XCTUnwrap(fake.movedFrames["saf"])
        // OrbStack clamps to 600px starting at x=12 (maxX=612). Safari must start at 612 + 12 = 624, preserving the 12pt gap!
        XCTAssertEqual(orbFrame, CGRect(x: 12, y: 12, width: 600, height: 1026))
        XCTAssertEqual(safFrame.minX, orbFrame.maxX + 12, accuracy: 0.5)
        XCTAssertEqual(safFrame.maxX, 1908, accuracy: 0.5)
    }

    func testMultiWindowUndoRestoresDistinctWindowsWithoutColliding() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        let term1Orig = CGRect(x: 40, y: 40, width: 500, height: 400)
        let term2Orig = CGRect(x: 700, y: 80, width: 520, height: 420)
        // Use synthetic IDs that won't match after an artificial ID mutation simulation; verify claimedWindowIDs prevents collision.
        let win1 = DiscoveredWindow(
            id: "100-cg-10",
            processIdentifier: 100,
            bundleIdentifier: "com.apple.Terminal",
            appDisplayName: "Terminal",
            disambiguationLabel: "door",
            frame: term1Orig,
            isFrontmostApp: true
        )
        let win2 = DiscoveredWindow(
            id: "100-cg-20",
            processIdentifier: 100,
            bundleIdentifier: "com.apple.Terminal",
            appDisplayName: "Terminal",
            disambiguationLabel: "api",
            frame: term2Orig,
            isFrontmostApp: false
        )
        fake.windows = [win1, win2]

        let terminal = AssignedApp(bundleIdentifier: "com.apple.Terminal", displayName: "Terminal")
        var layout = SavedLayout.starterTwoColumn(id: "dual-term", name: "Dual Term", display: fake.displays[0].reference)
        ZonePartitionEngine.assignApp(terminal, toZone: "zone-left", windowTitleHint: "door", in: &layout)
        ZonePartitionEngine.assignApp(terminal, toZone: "zone-right", windowTitleHint: "api", in: &layout)
        try state.saveLayout(layout)

        _ = state.applyLayoutImmediately(layout)
        // Simulate IDs falling back to PID-based lookup on undo.
        fake.windows[0].id = "100-idx-0"
        fake.windows[1].id = "100-idx-1"

        let undoReport = try XCTUnwrap(state.undoLastLayoutApplication())
        XCTAssertEqual(undoReport.restoredCount, 2)
        XCTAssertEqual(fake.movedFrames["100-idx-0"], term1Orig)
        XCTAssertEqual(fake.movedFrames["100-idx-1"], term2Orig)
    }

    func testSaveCurrentDraftRejectsSnapAndSameNamedBuiltInShortcutConflicts() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        // 1) Conflicts with Quick Snap chord `ctrl+opt+u`
        state.editor.updateLayoutName("My Layout")
        state.editor.updateShortcutChord("ctrl+opt+u")
        XCTAssertFalse(state.saveCurrentDraft())
        XCTAssertNotNil(state.editor.errorBanner)

        // 2) Naming the layout "Undo" must still reject the built-in Undo chord `opt+cmd+z`
        state.editor.updateLayoutName("Undo")
        state.editor.updateShortcutChord("opt+cmd+z")
        XCTAssertFalse(state.saveCurrentDraft())
        XCTAssertNotNil(state.editor.errorBanner)
    }

    func testURLRouterRejectsInvalidFocusModeAndEmptyShield() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        fake.displays = [fake.displays[0]] // single display, no blocked zones
        let state = AppState(configStore: store, windowManager: fake)

        // Assign all zones in a layout so there are no unassigned zones, blocked zones, or second displays.
        var fullAssigned = SavedLayout.starterTwoColumn(id: "full", name: "Full", display: fake.displays[0].reference)
        ZonePartitionEngine.assignApp(AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"), toZone: "zone-left", in: &fullAssigned)
        ZonePartitionEngine.assignApp(AssignedApp(bundleIdentifier: "com.apple.Notes", displayName: "Notes"), toZone: "zone-right", in: &fullAssigned)
        try state.saveLayout(fullAssigned)
        state.selectLayout(id: "full", forceDiscardUnsaved: true)
        defer { state.deactivateScreenBlocking() }

        CofferCommandAuth.tokenFileURLOverride = tempRoot.appendingPathComponent("mcp.token")
        defer { CofferCommandAuth.tokenFileURLOverride = nil }
        let token = CofferCommandAuth.ensureToken()

        XCTAssertFalse(
            CofferURLCommandRouter.handle(
                try XCTUnwrap(URL(string: "coffer://focus?mode=not-a-mode&token=\(token)")),
                appState: state
            )
        )
        XCTAssertFalse(
            CofferURLCommandRouter.handle(
                try XCTUnwrap(URL(string: "coffer://shield?active=true&token=\(token)")),
                appState: state
            )
        )
    }

    func testApplyLayoutImmediatelyLaunchesMissingAppsInSecondaryScreenSlices() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)
        state.launchWaitTimeout = 0

        var layout = SavedLayout.starterTwoColumn(id: "span-launch", name: "Span Launch", display: fake.displays[0].reference)
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"),
            toZone: "zone-left",
            in: &layout
        )
        layout.secondaryScreenSlices = [
            DisplayScreenSlice(
                display: fake.displays[1].reference,
                zones: [LayoutZone(id: "right-1", label: "Notes", order: 0, rect: .fullScreen)],
                assignments: [AppAssignment(zoneID: "right-1", app: AssignedApp(bundleIdentifier: "com.apple.Notes", displayName: "Notes"))]
            ),
        ]

        _ = state.applyLayoutImmediately(layout, launchMissingApps: true)
        XCTAssertEqual(Set(fake.launchedApps.map(\.bundleIdentifier)), ["com.apple.Safari", "com.apple.Notes"])
    }

    func testSystemFocusFilterSyncAppliesWorkspaceAndClearsWhenFocusEnds() async throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)
        defer {
            state.deactivateScreenBlocking()
            CofferFocusFilterRuntime.shared.appState = nil
        }

        var workLayout = SavedLayout.starterTwoColumn(id: "focus-work", name: "Focus Work", display: fake.displays[0].reference)
        workLayout.setTargetDisplay(fake.displays[1].reference, for: .work)
        workLayout.focusSchedule = FocusScheduleRule(preferredSetupProfile: .work)
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"),
            toZone: "zone-left",
            in: &workLayout
        )
        try state.saveLayout(workLayout)

        fake.windows = [
            DiscoveredWindow(
                id: "s1",
                processIdentifier: 10,
                bundleIdentifier: "com.apple.Safari",
                appDisplayName: "Safari",
                disambiguationLabel: "Safari",
                frame: CGRect(x: 20, y: 40, width: 800, height: 600),
                isFrontmostApp: true
            ),
        ]

        // 1) macOS Focus turns on with explicit workspaceID, setupProfile: .work, shieldOtherDisplays: true
        let report = state.applySystemFocusFilter(
            workspaceID: "focus-work",
            setupProfile: .work,
            shieldOtherDisplays: true,
            launchMissingApps: false
        )
        XCTAssertNotNil(report)
        XCTAssertEqual(state.activeSetupProfile, .work)
        XCTAssertEqual(state.activeSystemFocusWorkspaceID, "focus-work")
        XCTAssertEqual(state.activeFocusFilterSummary, "Focus Work")
        XCTAssertEqual(state.recommendedLayout()?.id, "focus-work")
        XCTAssertEqual(fake.movedFrames["s1"], CGRect(x: 1512, y: 0, width: 1720, height: 1415))
        XCTAssertTrue(state.isScreenBlockingActive)

        // 2) macOS Focus turns off (workspaceID: nil) -> clears state and shields
        let cleared = state.applySystemFocusFilter(
            workspaceID: nil,
            setupProfile: nil,
            shieldOtherDisplays: false,
            launchMissingApps: true
        )
        XCTAssertNil(cleared)
        XCTAssertNil(state.activeSystemFocusWorkspaceID)
        XCTAssertNil(state.activeFocusFilterSummary)
        XCTAssertFalse(state.isScreenBlockingActive)

        // 3) WorkspaceEntityQuery exposes saved workspaces to System Settings Focus Filters
        CofferFocusFilterRuntime.shared.appState = state
        let suggested = try await WorkspaceEntityQuery().suggestedEntities()
        XCTAssertTrue(suggested.contains(where: { $0.id == "focus-work" && $0.name == "Focus Work" }))
    }
}
