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
            focusMode: .work,
            startHour: 9,
            endHour: 17,
            preferredSetupProfile: .work,
            autoShieldOnFocus: false
        )
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"),
            toZone: "zone-left",
            in: &workLayout
        )

        var nightLayout = SavedLayout.starterTwoColumn(id: "night-rig", name: "Night Coding", display: fake.displays[0].reference)
        nightLayout.focusSchedule = FocusScheduleRule(
            focusMode: .deepWork,
            startHour: 21,
            endHour: 3,
            preferredSetupProfile: .regular,
            autoShieldOnFocus: false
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
        XCTAssertEqual(state.recommendedLayout(forHour: 10, focusMode: FocusModeKind.none)?.id, "work-rig")
        XCTAssertEqual(state.recommendedLayout(forHour: 23, focusMode: FocusModeKind.none)?.id, "night-rig")
        XCTAssertEqual(state.recommendedLayout(forHour: 1, focusMode: FocusModeKind.none)?.id, "night-rig")

        // 2) Triggering `coffer://focus?mode=work` switches SetupProfile to `.work` and applies `work-rig` on the Ultrawide display
        XCTAssertTrue(CofferURLCommandRouter.handle(try commandURL("coffer://focus?mode=work"), appState: state))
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
}
