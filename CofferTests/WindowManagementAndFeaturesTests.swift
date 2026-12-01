import CoreGraphics
import Foundation
import XCTest
@testable import Coffer

@MainActor
final class FakeWindowManager: WindowManaging {
    var trusted = true
    var displays: [ConnectedDisplay] = [
        ConnectedDisplay(
            reference: .builtInPreview,
            usableFrame: CGRect(x: 0, y: 25, width: 1512, height: 957),
            fullFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            appKitFrame: CGRect(x: 0, y: 0, width: 1512, height: 982)
        ),
        ConnectedDisplay(
            reference: DisplayReference(
                displayUUID: "work-ultrawide",
                localizedName: "Ultrawide 34\"",
                pixelWidth: 3440,
                pixelHeight: 1440,
                scaleFactor: 1.0
            ),
            usableFrame: CGRect(x: 1512, y: 0, width: 3440, height: 1415),
            fullFrame: CGRect(x: 1512, y: 0, width: 3440, height: 1440),
            appKitFrame: CGRect(x: 1512, y: 0, width: 3440, height: 1440)
        ),
    ]
    var windows: [DiscoveredWindow] = []
    var focusedWindow: DiscoveredWindow?
    var simulatedRejection: WindowMoveOutcome?
    var minimumWidthByWindowID: [String: CGFloat] = [:]
    /// Windows that land narrower than asked, like a terminal snapping to whole character cells.
    var snappedWidthByWindowID: [String: CGFloat] = [:]
    private(set) var movedFrames: [String: CGRect] = [:]
    private(set) var raisedWindowIDs: [String] = []
    private(set) var broughtToFrontPIDs: [pid_t] = []
    private(set) var launchedApps: [(bundleIdentifier: String, launchTarget: String?)] = []
    private(set) var lastRequestedBundleFilter: Set<String>?
    private(set) var totalWindowsScanned = 0

    func isAccessibilityTrusted() -> Bool { trusted }
    func requestAccessibilityPermissionPrompt() {}
    func openAccessibilitySettings() {}
    func connectedDisplays() -> [ConnectedDisplay] { displays }
    func enumerateEligibleWindows(bundleIdentifiers: Set<String>?) -> [DiscoveredWindow] {
        guard trusted else { return [] }
        lastRequestedBundleFilter = bundleIdentifiers
        guard let bundleIdentifiers else {
            totalWindowsScanned += windows.count
            return windows
        }
        let lower = Set(bundleIdentifiers.map { $0.lowercased() })
        let filtered = windows.filter { lower.contains($0.bundleIdentifier.lowercased()) }
        totalWindowsScanned += filtered.count
        return filtered
    }
    func focusedEligibleWindow() -> DiscoveredWindow? { trusted ? focusedWindow : nil }

    func setWindowFrame(_ window: DiscoveredWindow, to targetFrame: CGRect) -> WindowMoveOutcome {
        guard trusted else { return .permissionMissing }
        if let simulatedRejection {
            return simulatedRejection
        }
        var actual = targetFrame
        if let minWidth = minimumWidthByWindowID[window.id], actual.width < minWidth {
            actual.size.width = minWidth
        }
        if let snapped = snappedWidthByWindowID[window.id], snapped < actual.width {
            actual.size.width = snapped
        }
        movedFrames[window.id] = actual
        return .moved(windowID: window.id, appName: window.appDisplayName, targetFrame: actual)
    }

    func raiseWindowToFront(_ window: DiscoveredWindow) {
        raisedWindowIDs.append(window.id)
    }

    func bringApplicationToFront(processIdentifier: pid_t) {
        broughtToFrontPIDs.append(processIdentifier)
    }

    @discardableResult
    func launchApplicationIfNeeded(bundleIdentifier: String, launchTarget: String?) -> Bool {
        guard trusted else { return false }
        launchedApps.append((bundleIdentifier: bundleIdentifier, launchTarget: launchTarget))
        let index = windows.count + 1
        let spawnedID = "launched-\(index)-\(bundleIdentifier)"
        let label = launchTarget.map { "\(bundleIdentifier) — \($0)" } ?? bundleIdentifier
        windows.append(
            DiscoveredWindow(
                id: spawnedID,
                processIdentifier: pid_t(900 + index),
                bundleIdentifier: bundleIdentifier,
                appDisplayName: bundleIdentifier,
                disambiguationLabel: label,
                frame: CGRect(x: 80, y: 80, width: 900, height: 650),
                isFrontmostApp: true
            )
        )
        return true
    }
}

@MainActor
final class WindowManagementAndFeaturesTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("CofferPhase3Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    func testQuickPlacementHandlesPermissionDeniedNoWindowAndMoveSuccess() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        // 1) Permission denied
        fake.trusted = false
        XCTAssertEqual(state.performQuickPlacement(.leftHalf), .permissionMissing)

        // 2) Trusted but no focused window
        fake.trusted = true
        fake.focusedWindow = nil
        XCTAssertEqual(state.performQuickPlacement(.leftHalf), .noEligibleFocusedWindow)

        // 3) Focused window moves to left half of usable frame
        let safariWindow = DiscoveredWindow(
            id: "win-1",
            processIdentifier: 101,
            bundleIdentifier: "com.apple.Safari",
            appDisplayName: "Safari",
            disambiguationLabel: "Window 1",
            frame: CGRect(x: 100, y: 100, width: 800, height: 600),
            isFrontmostApp: true
        )
        fake.focusedWindow = safariWindow
        let outcome = state.performQuickPlacement(.leftHalf)
        XCTAssertEqual(
            outcome,
            .moved(
                windowID: "win-1",
                appName: "Safari",
                targetFrame: CGRect(x: 0, y: 25, width: 756, height: 957)
            )
        )

        // 4) Position rejected outcome surfaces cleanly without crashing
        fake.simulatedRejection = .positionRejected(appName: "Safari")
        XCTAssertEqual(state.performQuickPlacement(.rightHalf), .positionRejected(appName: "Safari"))
    }

    func testSetupProfilesRouteLayoutToDifferentScreensInRegularVsWork() throws {
        let regularScreen = DisplayReference.builtInPreview
        let workScreen = DisplayReference(
            displayUUID: "work-ultrawide",
            localizedName: "Ultrawide 34\"",
            pixelWidth: 3440,
            pixelHeight: 1440,
            scaleFactor: 1.0
        )

        var layout = SavedLayout.starterThreeZone(id: "coding", name: "Coding", display: regularScreen)
        layout.setTargetDisplay(regularScreen, for: .regular)
        layout.setTargetDisplay(workScreen, for: .work)

        XCTAssertEqual(layout.resolvedTargetDisplay(for: .regular), regularScreen)
        XCTAssertEqual(layout.resolvedTargetDisplay(for: .work), workScreen)

        let store = CofferConfigStore(preferredRootURL: tempRoot)
        var snapshot = try store.loadOrBootstrap(seedStarterLayouts: false)
        snapshot = try store.saveLayout(layout, in: snapshot)

        let reloaded = try store.forceReloadFromDisk()
        let saved = try XCTUnwrap(reloaded.layouts.first)
        XCTAssertEqual(saved.resolvedTargetDisplay(for: .regular), regularScreen)
        XCTAssertEqual(saved.resolvedTargetDisplay(for: .work), workScreen)
    }

    func testCaptureFromScreenProducesValidGaplessLayoutDraft() throws {
        let fake = FakeWindowManager()
        let display = fake.displays[0]

        let windows: [DiscoveredWindow] = [
            DiscoveredWindow(
                id: "w1",
                processIdentifier: 201,
                bundleIdentifier: "com.todesktop.230313mzl4w4u92",
                appDisplayName: "Cursor",
                disambiguationLabel: "Window 1",
                frame: CGRect(x: 0, y: 25, width: 900, height: 950),
                isFrontmostApp: true
            ),
            DiscoveredWindow(
                id: "w2",
                processIdentifier: 202,
                bundleIdentifier: "com.apple.Safari",
                appDisplayName: "Safari",
                disambiguationLabel: "Window 1",
                frame: CGRect(x: 900, y: 25, width: 612, height: 470),
                isFrontmostApp: false
            ),
            DiscoveredWindow(
                id: "w3",
                processIdentifier: 203,
                bundleIdentifier: "com.apple.Terminal",
                appDisplayName: "Terminal",
                disambiguationLabel: "Window 1",
                frame: CGRect(x: 900, y: 500, width: 612, height: 480),
                isFrontmostApp: false
            ),
        ]

        let draft = try XCTUnwrap(
            ScreenArrangementCapture.captureDraft(
                from: windows,
                on: display,
                profile: .regular,
                layoutName: "Captured Coding"
            )
        )

        XCTAssertEqual(draft.zones.count, 3)
        XCTAssertEqual(draft.assignments.count, 3)
        XCTAssertNoThrow(try LayoutValidator.validate(draft))
    }

    func testCaptureCeilingEightProducesValidGaplessPartitionsAndDoesNotDropAppsFiveThroughEight() throws {
        let fake = FakeWindowManager()
        let display = fake.displays[0]
        let usable = display.usableFrame

        let names = ["Cursor", "Safari", "Terminal", "Notes", "Simulator", "Obsidian", "Xcode", "Finder", "DroppedNinth"]
        let bundles = [
            "com.todesktop.230313mzl4w4u92",
            "com.apple.Safari",
            "com.apple.Terminal",
            "com.apple.Notes",
            "com.apple.iphonesimulator",
            "md.obsidian",
            "com.apple.dt.Xcode",
            "com.apple.finder",
            "com.apple.Music",
        ]
        let windows: [DiscoveredWindow] = (0..<9).map { idx in
            let col = idx % 3
            let row = idx / 3
            return DiscoveredWindow(
                id: "w\(idx + 1)",
                processIdentifier: pid_t(300 + idx),
                bundleIdentifier: bundles[idx],
                appDisplayName: names[idx],
                disambiguationLabel: names[idx],
                frame: CGRect(
                    x: usable.minX + CGFloat(col) * usable.width / 3,
                    y: usable.minY + CGFloat(row) * usable.height / 3,
                    width: usable.width / 3,
                    height: usable.height / 3
                ),
                isFrontmostApp: idx == 0
            )
        }

        for count in 5...8 {
            let draft = try XCTUnwrap(
                ScreenArrangementCapture.captureDraft(
                    from: Array(windows.prefix(count)),
                    on: display,
                    profile: .regular,
                    layoutName: "Captured \(count)"
                )
            )
            XCTAssertEqual(draft.zones.count, count, "\(count) apps must produce \(count) zones, not a 2×2 dump")
            XCTAssertEqual(draft.assignments.count, count)
            XCTAssertNoThrow(try LayoutValidator.validate(draft))
        }

        let eightPlus = try XCTUnwrap(
            ScreenArrangementCapture.captureDraft(
                from: windows,
                on: display,
                profile: .regular,
                layoutName: "Captured 9"
            )
        )
        XCTAssertEqual(eightPlus.zones.count, 8)
        XCTAssertEqual(eightPlus.assignments.count, 8)
        XCTAssertFalse(eightPlus.assignments.contains(where: { $0.app.bundleIdentifier == "com.apple.Music" }))
        XCTAssertNoThrow(try LayoutValidator.validate(eightPlus))
    }

    func testAddVisibleWindowsFillsEmptyZonesWithoutReplacingThePartition() throws {
        let fake = FakeWindowManager()
        let display = fake.displays[0]
        var layout = SavedLayout.starterTwoColumn(name: "Coding", display: display.reference)
        ZonePartitionEngine.assignApp(
            AssignedApp(bundleIdentifier: "com.todesktop.230313mzl4w4u92", displayName: "Cursor"),
            toZone: "zone-left",
            in: &layout
        )
        let originalZoneRects = layout.zones.map(\.rect)

        fake.windows = [
            DiscoveredWindow(
                id: "cursor",
                processIdentifier: 1,
                bundleIdentifier: "com.todesktop.230313mzl4w4u92",
                appDisplayName: "Cursor",
                disambiguationLabel: "Cursor",
                frame: CGRect(x: 0, y: 25, width: 756, height: 957),
                isFrontmostApp: true
            ),
            DiscoveredWindow(
                id: "sim",
                processIdentifier: 2,
                bundleIdentifier: "com.apple.iphonesimulator",
                appDisplayName: "Simulator",
                disambiguationLabel: "Simulator",
                frame: CGRect(x: 756, y: 25, width: 756, height: 957),
                isFrontmostApp: false
            ),
        ]

        let filled = ScreenArrangementCapture.fillUnassignedZones(
            in: &layout,
            from: fake.windows,
            on: display
        )
        XCTAssertEqual(filled, 1)
        XCTAssertEqual(layout.zones.map(\.rect), originalZoneRects)
        XCTAssertEqual(ZonePartitionEngine.assignedApp(forZone: "zone-left", in: layout)?.displayName, "Cursor")
        XCTAssertEqual(ZonePartitionEngine.assignedApp(forZone: "zone-right", in: layout)?.displayName, "Simulator")
        XCTAssertNoThrow(try LayoutValidator.validate(layout))
    }

    func testScreenBlockPlannerShieldsOtherDisplaysAndBlockedZones() throws {
        let fake = FakeWindowManager()
        var layout = SavedLayout.starterTwoColumn(display: fake.displays[0].reference)
        layout.screenBlocking = ScreenBlockingSettings(blockOtherDisplays: true, shieldOpacity: 0.92)
        layout.zones[1].isScreenBlocked = true

        let regions = ScreenBlockPlanner.plannedRegions(
            for: layout,
            profile: .regular,
            connectedDisplays: fake.displays
        )

        // Expect 1 region for the secondary Ultrawide display + 1 region for the blocked right zone on the primary display.
        XCTAssertEqual(regions.count, 2)
        XCTAssertTrue(regions.contains(where: { $0.id.hasPrefix("display-") }))
        XCTAssertTrue(regions.contains(where: { $0.id == "zone-zone-right" }))
    }

    func testDisplayHotplugRemovesUnpluggedMonitorFromDropdownAndSyncsRenamedIdenticalMonitor() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()

        let builtIn = fake.displays[0]
        let dell1 = ConnectedDisplay(
            reference: DisplayReference(
                displayUUID: "dell-1-uuid",
                localizedName: "DELL P2419H (1)",
                pixelWidth: 1920,
                pixelHeight: 1080,
                scaleFactor: 1.0
            ),
            usableFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1055),
            fullFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
            appKitFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        )
        let dell2 = ConnectedDisplay(
            reference: DisplayReference(
                displayUUID: "dell-2-uuid",
                localizedName: "DELL P2419H (2)",
                pixelWidth: 1920,
                pixelHeight: 1080,
                scaleFactor: 1.0
            ),
            usableFrame: CGRect(x: -3840, y: 0, width: 1920, height: 1055),
            fullFrame: CGRect(x: -3840, y: 0, width: 1920, height: 1080),
            appKitFrame: CGRect(x: -3840, y: 0, width: 1920, height: 1080)
        )
        fake.displays = [builtIn, dell1, dell2]

        let state = AppState(configStore: store, windowManager: fake)
        // Dropdown contains ONLY the 3 connected displays (sorted left-to-right), no fake Studio Display mocks.
        XCTAssertEqual(
            state.editor.availableDisplays.map(\.localizedName),
            ["DELL P2419H (2)", "DELL P2419H (1)", "Built-in Display"]
        )

        // Target DELL P2419H (1) for Regular setup.
        state.selectTargetDisplayForActiveProfile(dell1.reference, flashOnScreen: false)
        XCTAssertEqual(state.editor.currentSetupDisplay.localizedName, "DELL P2419H (1)")

        // Now unplug DELL P2419H (2); macOS renames the remaining Dell from "DELL P2419H (1)" -> "DELL P2419H" with the same UUID.
        var renamedDell1 = dell1
        renamedDell1.reference.localizedName = "DELL P2419H"
        fake.displays = [builtIn, renamedDell1]
        state.syncConnectedDisplays()

        XCTAssertEqual(
            state.editor.availableDisplays.map(\.localizedName),
            ["DELL P2419H", "Built-in Display"]
        )
        XCTAssertEqual(state.editor.currentSetupDisplay.localizedName, "DELL P2419H")
        XCTAssertNil(state.editor.unpluggedTargetDisplayForActiveProfile)
    }

    func testScopedEnumerationSkipsUnassignedRunningAppsDuringPreflightAndApply() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let fake = FakeWindowManager()
        let state = AppState(configStore: store, windowManager: fake)

        // Simulate 25 running apps on the Mac (2 assigned + 23 unrelated background apps).
        var simulatedWindows: [DiscoveredWindow] = [
            DiscoveredWindow(id: "safari", processIdentifier: 1, bundleIdentifier: "com.apple.Safari", appDisplayName: "Safari", disambiguationLabel: "Safari", frame: .zero, isFrontmostApp: true),
            DiscoveredWindow(id: "obsidian", processIdentifier: 2, bundleIdentifier: "md.obsidian", appDisplayName: "Obsidian", disambiguationLabel: "Obsidian", frame: .zero, isFrontmostApp: false),
        ]
        for idx in 1...23 {
            simulatedWindows.append(
                DiscoveredWindow(
                    id: "bg-\(idx)",
                    processIdentifier: pid_t(100 + idx),
                    bundleIdentifier: "com.example.background\(idx)",
                    appDisplayName: "Background \(idx)",
                    disambiguationLabel: "Window",
                    frame: .zero,
                    isFrontmostApp: false
                )
            )
        }
        fake.windows = simulatedWindows

        var layout = SavedLayout.starterTwoColumn(id: "perf", name: "Perf", display: fake.displays[0].reference)
        ZonePartitionEngine.assignApp(AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"), toZone: "zone-left", in: &layout)
        ZonePartitionEngine.assignApp(AssignedApp(bundleIdentifier: "md.obsidian", displayName: "Obsidian"), toZone: "zone-right", in: &layout)
        try state.saveLayout(layout)

        _ = state.applyLayoutImmediately(layout)

        // Only the 2 assigned apps were queried across preflight + apply (4 windows total instead of 2 × 25 = 50 — a 92% IPC reduction).
        XCTAssertEqual(fake.lastRequestedBundleFilter, ["com.apple.safari", "md.obsidian"])
        XCTAssertEqual(fake.totalWindowsScanned, 4)
    }
}
