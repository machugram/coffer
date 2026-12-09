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

    private(set) var fullScreenWindowIDs: [String] = []
    func enterNativeFullScreen(_ window: DiscoveredWindow, on targetFrame: CGRect) -> WindowMoveOutcome {
        let outcome = setWindowFrame(window, to: targetFrame)
        if outcome.isSuccess {
            fullScreenWindowIDs.append(window.id)
        }
        return outcome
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

    private func applyToFake(zones: [LayoutZone], appZoneID: String) -> FakeWindowManager {
        let manager = FakeWindowManager()
        manager.windows = [
            DiscoveredWindow(
                id: "safari-1",
                processIdentifier: 101,
                bundleIdentifier: "com.apple.Safari",
                appDisplayName: "Safari",
                disambiguationLabel: "Safari",
                frame: CGRect(x: 80, y: 80, width: 900, height: 650),
                isFrontmostApp: true
            ),
        ]
        var layout = SavedLayout.starterThreeZone()
        layout.zones = zones
        layout.assignments = [
            AppAssignment(zoneID: appZoneID, app: AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari")),
        ]
        let plan = LayoutApplyCoordinator.buildPreflightPlan(
            for: layout,
            profile: .regular,
            defaultSoftFocus: false,
            windowManager: manager
        )
        _ = LayoutApplyCoordinator.executeConfirmedPlan(plan, windowManager: manager)
        return manager
    }

    func testLoneZoneUsesNativeFullScreen() {
        let zone = LayoutZone(id: "only", label: "Only", order: 0, rect: .fullScreen)
        XCTAssertEqual(applyToFake(zones: [zone], appZoneID: "only").fullScreenWindowIDs, ["safari-1"])
    }

    func testOneAppBesideEmptyZonesStaysInItsZone() {
        let manager = applyToFake(zones: SavedLayout.starterThreeZone().zones, appZoneID: "zone-top-right")
        XCTAssertTrue(manager.fullScreenWindowIDs.isEmpty)
        XCTAssertNotNil(manager.movedFrames["safari-1"])
    }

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

    func testDisplayGeometryAssignsSpatialRolesRegardlessOfInputOrder() {
        let main = ConnectedDisplay(
            reference: DisplayReference(displayUUID: "main", localizedName: "Built-in", pixelWidth: 3024, pixelHeight: 1964, scaleFactor: 2.0),
            usableFrame: CGRect(x: 0, y: 25, width: 1512, height: 957),
            fullFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            appKitFrame: CGRect(x: 0, y: 0, width: 1512, height: 982)
        )
        let left1 = ConnectedDisplay(
            reference: DisplayReference(displayUUID: "left-1", localizedName: "DELL 1", pixelWidth: 1920, pixelHeight: 1080, scaleFactor: 1.0),
            usableFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1055),
            fullFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
            appKitFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        )
        let left2 = ConnectedDisplay(
            reference: DisplayReference(displayUUID: "left-2", localizedName: "DELL 2", pixelWidth: 1920, pixelHeight: 1080, scaleFactor: 1.0),
            usableFrame: CGRect(x: -3840, y: 0, width: 1920, height: 1055),
            fullFrame: CGRect(x: -3840, y: 0, width: 1920, height: 1080),
            appKitFrame: CGRect(x: -3840, y: 0, width: 1920, height: 1080)
        )
        let right1 = ConnectedDisplay(
            reference: DisplayReference(displayUUID: "right-1", localizedName: "LG", pixelWidth: 2560, pixelHeight: 1440, scaleFactor: 1.0),
            usableFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1415),
            fullFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
            appKitFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1440)
        )
        let above1 = ConnectedDisplay(
            reference: DisplayReference(displayUUID: "above-1", localizedName: "Top Monitor", pixelWidth: 2560, pixelHeight: 1440, scaleFactor: 1.0),
            usableFrame: CGRect(x: -400, y: -1440, width: 2560, height: 1440),
            fullFrame: CGRect(x: -400, y: -1440, width: 2560, height: 1440),
            appKitFrame: CGRect(x: -400, y: 982, width: 2560, height: 1440)
        )

        // Pass in shuffled left-to-right order (not main-first).
        let roles = DisplayGeometry.rolesByDisplayID(for: [left2, above1, right1, left1, main])
        XCTAssertEqual(roles[main.id], .main)
        XCTAssertEqual(roles[left1.id], .left(1))
        XCTAssertEqual(roles[left2.id], .left(2))
        XCTAssertEqual(roles[right1.id], .right(1))
        XCTAssertEqual(roles[above1.id], .above(1))
        XCTAssertEqual(DisplayGeometry.mainDisplay(in: [left2, right1, main])?.id, main.id)
    }

    func testRoleFallbackPrecedenceAndStrictSideNonClobbering() {
        let bobMain = ConnectedDisplay(
            reference: DisplayReference(displayUUID: "bob-main", localizedName: "MacBook Pro", pixelWidth: 3024, pixelHeight: 1964, scaleFactor: 2.0, role: .main),
            usableFrame: CGRect(x: 0, y: 25, width: 1512, height: 957),
            fullFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            appKitFrame: CGRect(x: 0, y: 0, width: 1512, height: 982)
        )
        let bobRight = ConnectedDisplay(
            reference: DisplayReference(displayUUID: "bob-right", localizedName: "LG 4K", pixelWidth: 3840, pixelHeight: 2160, scaleFactor: 2.0, role: .right(1)),
            usableFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1055),
            fullFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
            appKitFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        )

        // 1) UUID beats role even if the monitor physically moved sides.
        let movedRef = DisplayReference(
            displayUUID: "bob-right",
            localizedName: "LG 4K",
            pixelWidth: 3840,
            pixelHeight: 2160,
            scaleFactor: 2.0,
            role: .left(1)
        )
        let byUUID = DisplayGeometry.matchDisplayWithDetails(movedRef, in: [bobMain, bobRight])
        XCTAssertEqual(byUUID?.display.id, bobRight.id)
        XCTAssertEqual(byUUID?.method, .uuid)

        // 2) Foreign UUID with matching role resolves via .role.
        let aliceRight = DisplayReference(
            displayUUID: "alice-studio",
            localizedName: "Studio Display",
            pixelWidth: 5120,
            pixelHeight: 2880,
            scaleFactor: 2.0,
            role: .right(1)
        )
        let aliceRightLayout = SavedLayout.starterTwoColumn(id: "a-right", name: "Alice Right", display: aliceRight)
        let resolvedRight = DisplayGeometry.resolveDisplayWithDetails(
            for: aliceRightLayout,
            profile: .regular,
            connected: [bobMain, bobRight]
        )
        XCTAssertEqual(resolvedRight?.display.id, bobRight.id)
        XCTAssertEqual(resolvedRight?.method, .role)

        // 3) Remembered fallback beats role fallback.
        var overriddenLayout = aliceRightLayout
        overriddenLayout.setRememberedFallback(bobMain.reference, for: .regular)
        let resolvedOverride = DisplayGeometry.resolveDisplayWithDetails(
            for: overriddenLayout,
            profile: .regular,
            connected: [bobMain, bobRight]
        )
        XCTAssertEqual(resolvedOverride?.display.id, bobMain.id)
        XCTAssertEqual(resolvedOverride?.method, .rememberedFallback)

        // 4) Strict side match: Alice's .right(1) does NOT clobber Bob's .main when Bob is unplugged (only main connected).
        XCTAssertNil(
            DisplayGeometry.resolveDisplayWithDetails(
                for: aliceRightLayout,
                profile: .regular,
                connected: [bobMain]
            )
        )

        // 5) Opposite-side desk: Alice's .left(1) does NOT auto-resolve on [bobMain, bobRight],
        //    and preferredUnresolvedFallback pre-selects bobRight (not bobMain) for 1-click confirmation.
        let aliceLeft = DisplayReference(
            displayUUID: "alice-left",
            localizedName: "Dell Left",
            pixelWidth: 1920,
            pixelHeight: 1080,
            scaleFactor: 1.0,
            role: .left(1)
        )
        let aliceLeftLayout = SavedLayout.starterTwoColumn(id: "a-left", name: "Alice Left", display: aliceLeft)
        XCTAssertNil(
            DisplayGeometry.resolveDisplayWithDetails(
                for: aliceLeftLayout,
                profile: .regular,
                connected: [bobMain, bobRight]
            )
        )
        let fake = FakeWindowManager()
        fake.displays = [bobMain, bobRight]
        let plan = LayoutApplyCoordinator.buildPreflightPlan(
            for: aliceLeftLayout,
            profile: .regular,
            defaultSoftFocus: true,
            windowManager: fake
        )
        XCTAssertNil(plan.resolvedDisplay)
        XCTAssertTrue(plan.needsHumanReview)
        XCTAssertEqual(plan.userSelectedFallbackDisplay?.id, bobRight.id)
    }

    func testCaptureExcludesMinimizedAndOccludedBackgroundWindows() throws {
        let display = ConnectedDisplay(
            reference: DisplayReference(displayUUID: "retina", localizedName: "Built-in Retina Display", pixelWidth: 3024, pixelHeight: 1964, scaleFactor: 2.0, role: .main),
            usableFrame: CGRect(x: 0, y: 33, width: 1458, height: 949),
            fullFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            appKitFrame: CGRect(x: 0, y: 0, width: 1512, height: 982)
        )

        let windows: [DiscoveredWindow] = [
            // 3 visible front tiled apps (~60% left Finder, top-right OrbStack, bottom-right Passwords)
            DiscoveredWindow(id: "w-finder", processIdentifier: 1, bundleIdentifier: "com.apple.finder", appDisplayName: "Finder", disambiguationLabel: "Finder", frame: CGRect(x: 0, y: 33, width: 875, height: 949), isFrontmostApp: false, zOrderIndex: 0),
            DiscoveredWindow(id: "w-orb", processIdentifier: 2, bundleIdentifier: "dev.kdrag0n.MacVirt", appDisplayName: "OrbStack", disambiguationLabel: "OrbStack", frame: CGRect(x: 875, y: 33, width: 583, height: 475), isFrontmostApp: false, zOrderIndex: 1),
            DiscoveredWindow(id: "w-pass", processIdentifier: 3, bundleIdentifier: "com.apple.Passwords", appDisplayName: "Passwords", disambiguationLabel: "Passwords", frame: CGRect(x: 875, y: 508, width: 583, height: 474), isFrontmostApp: true, zOrderIndex: 2),
            // 3 completely buried windows behind the tiled desk
            DiscoveredWindow(id: "w-agy", processIdentifier: 4, bundleIdentifier: "com.google.antigravity", appDisplayName: "Antigravity", disambiguationLabel: "Antigravity", frame: CGRect(x: 52, y: 33, width: 1400, height: 868), isFrontmostApp: false, zOrderIndex: 3),
            DiscoveredWindow(id: "w-sys", processIdentifier: 5, bundleIdentifier: "com.apple.systempreferences", appDisplayName: "System Settings", disambiguationLabel: "System Settings", frame: CGRect(x: 368, y: 472, width: 723, height: 470), isFrontmostApp: false, zOrderIndex: 4),
            DiscoveredWindow(id: "w-chrome", processIdentifier: 6, bundleIdentifier: "com.google.Chrome", appDisplayName: "Google Chrome", disambiguationLabel: "Chrome", frame: CGRect(x: 221, y: 47, width: 1200, height: 755), isFrontmostApp: false, zOrderIndex: 5),
            // 1 minimized window in the Dock
            DiscoveredWindow(id: "w-min", processIdentifier: 7, bundleIdentifier: "com.apple.Notes", appDisplayName: "Notes", disambiguationLabel: "Notes (Minimized)", frame: CGRect(x: 0, y: 33, width: 900, height: 700), isFrontmostApp: false, isMinimized: true, zOrderIndex: nil),
        ]

        let draft = try XCTUnwrap(
            ScreenArrangementCapture.captureDraft(from: windows, on: display, profile: .regular, layoutName: "Visible Only")
        )
        XCTAssertNoThrow(try LayoutValidator.validate(draft))
        XCTAssertEqual(draft.zones.count, 3)
        XCTAssertEqual(
            Set(draft.assignments.map(\.app.bundleIdentifier)),
            ["com.apple.finder", "dev.kdrag0n.MacVirt", "com.apple.Passwords"]
        )

        let finderZone = try XCTUnwrap(draft.zones.first(where: { ZonePartitionEngine.assignedApp(forZone: $0.id, in: draft)?.displayName == "Finder" }))
        let orbZone = try XCTUnwrap(draft.zones.first(where: { ZonePartitionEngine.assignedApp(forZone: $0.id, in: draft)?.displayName == "OrbStack" }))
        let passZone = try XCTUnwrap(draft.zones.first(where: { ZonePartitionEngine.assignedApp(forZone: $0.id, in: draft)?.displayName == "Passwords" }))

        XCTAssertEqual(finderZone.rect.width, 0.60, accuracy: 0.02)
        XCTAssertEqual(finderZone.rect.height, 1.0, accuracy: 1e-6)
        XCTAssertEqual(orbZone.rect.minX, finderZone.rect.maxX, accuracy: 1e-6)
        XCTAssertEqual(orbZone.rect.height, 0.50, accuracy: 0.02)
        XCTAssertEqual(passZone.rect.minY, orbZone.rect.maxY, accuracy: 1e-6)
    }

    func testCapturePreservesTopBottomTwoWindowSplitAndFourWindowRealGeometry() throws {
        let display = FakeWindowManager().displays[0]
        let usable = display.usableFrame

        // 1) Top / Bottom 40% / 60% split
        let stackedTwo: [DiscoveredWindow] = [
            DiscoveredWindow(id: "top", processIdentifier: 1, bundleIdentifier: "com.apple.Safari", appDisplayName: "Safari", disambiguationLabel: "Safari", frame: CGRect(x: usable.minX, y: usable.minY, width: usable.width, height: usable.height * 0.40), isFrontmostApp: true),
            DiscoveredWindow(id: "bot", processIdentifier: 2, bundleIdentifier: "com.apple.Terminal", appDisplayName: "Terminal", disambiguationLabel: "Terminal", frame: CGRect(x: usable.minX, y: usable.minY + usable.height * 0.40, width: usable.width, height: usable.height * 0.60), isFrontmostApp: false),
        ]
        let twoDraft = try XCTUnwrap(
            ScreenArrangementCapture.captureDraft(from: stackedTwo, on: display, profile: .regular)
        )
        XCTAssertNoThrow(try LayoutValidator.validate(twoDraft))
        XCTAssertEqual(twoDraft.zones.count, 2)
        let topZone = try XCTUnwrap(twoDraft.zones.first(where: { ZonePartitionEngine.assignedApp(forZone: $0.id, in: twoDraft)?.displayName == "Safari" }))
        let botZone = try XCTUnwrap(twoDraft.zones.first(where: { ZonePartitionEngine.assignedApp(forZone: $0.id, in: twoDraft)?.displayName == "Terminal" }))
        XCTAssertEqual(topZone.rect.width, 1.0, accuracy: 1e-6)
        XCTAssertEqual(topZone.rect.height, 0.40, accuracy: 0.02)
        XCTAssertEqual(botZone.rect.minY, topZone.rect.maxY, accuracy: 1e-6)
        XCTAssertEqual(botZone.rect.height, 0.60, accuracy: 0.02)

        // 2) 4 windows with non-uniform top (60/40) and bottom (30/70) rows — every app must land in its quadrant
        let fourWindows: [DiscoveredWindow] = [
            DiscoveredWindow(id: "tl", processIdentifier: 1, bundleIdentifier: "com.apple.Safari", appDisplayName: "Safari", disambiguationLabel: "Safari", frame: CGRect(x: usable.minX, y: usable.minY, width: usable.width * 0.60, height: usable.height * 0.50), isFrontmostApp: false),
            DiscoveredWindow(id: "tr", processIdentifier: 2, bundleIdentifier: "com.apple.Notes", appDisplayName: "Notes", disambiguationLabel: "Notes", frame: CGRect(x: usable.minX + usable.width * 0.60, y: usable.minY, width: usable.width * 0.40, height: usable.height * 0.50), isFrontmostApp: false),
            DiscoveredWindow(id: "bl", processIdentifier: 3, bundleIdentifier: "com.apple.finder", appDisplayName: "Finder", disambiguationLabel: "Finder", frame: CGRect(x: usable.minX, y: usable.minY + usable.height * 0.50, width: usable.width * 0.30, height: usable.height * 0.50), isFrontmostApp: false),
            DiscoveredWindow(id: "br", processIdentifier: 4, bundleIdentifier: "com.apple.Terminal", appDisplayName: "Terminal", disambiguationLabel: "Terminal", frame: CGRect(x: usable.minX + usable.width * 0.30, y: usable.minY + usable.height * 0.50, width: usable.width * 0.70, height: usable.height * 0.50), isFrontmostApp: true),
        ]
        let fourDraft = try XCTUnwrap(
            ScreenArrangementCapture.captureDraft(from: fourWindows, on: display, profile: .regular)
        )
        XCTAssertNoThrow(try LayoutValidator.validate(fourDraft))
        XCTAssertEqual(fourDraft.zones.count, 4)

        func zone(for appName: String) -> LayoutZone? {
            fourDraft.zones.first { ZonePartitionEngine.assignedApp(forZone: $0.id, in: fourDraft)?.displayName == appName }
        }
        XCTAssertEqual(try XCTUnwrap(zone(for: "Safari")).rect.width, 0.60, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(zone(for: "Notes")).rect.minX, 0.60, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(zone(for: "Finder")).rect.width, 0.30, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(zone(for: "Finder")).rect.minY, 0.50, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(zone(for: "Terminal")).rect.minX, 0.30, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(zone(for: "Terminal")).rect.minY, 0.50, accuracy: 0.02)
    }

    func testCaptureHandlesMultiRowComplexDeskLikeSixTiledWindows() throws {
        let dell = ConnectedDisplay(
            reference: DisplayReference(displayUUID: "dell-1", localizedName: "DELL P2419H (1)", pixelWidth: 1920, pixelHeight: 1080, scaleFactor: 1.0, role: .left(1)),
            usableFrame: CGRect(x: -1920, y: -98, width: 1920, height: 1080),
            fullFrame: CGRect(x: -1920, y: -98, width: 1920, height: 1080),
            appKitFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        )

        // Mirrors a real 6-app tiled desktop on DELL P2419H (1)
        let windows: [DiscoveredWindow] = [
            DiscoveredWindow(id: "saf", processIdentifier: 1, bundleIdentifier: "com.apple.Safari", appDisplayName: "Safari", disambiguationLabel: "Safari", frame: CGRect(x: -1920, y: -68, width: 1133, height: 525), isFrontmostApp: true, zOrderIndex: 0),
            DiscoveredWindow(id: "pag", processIdentifier: 2, bundleIdentifier: "com.apple.iWork.Pages", appDisplayName: "Pages", disambiguationLabel: "Pages", frame: CGRect(x: -787, y: -68, width: 787, height: 525), isFrontmostApp: false, zOrderIndex: 1),
            DiscoveredWindow(id: "fnd", processIdentifier: 3, bundleIdentifier: "com.apple.finder", appDisplayName: "Finder", disambiguationLabel: "Finder", frame: CGRect(x: -1920, y: 457, width: 566, height: 525), isFrontmostApp: false, zOrderIndex: 2),
            DiscoveredWindow(id: "trm", processIdentifier: 4, bundleIdentifier: "com.apple.Terminal", appDisplayName: "Terminal", disambiguationLabel: "Terminal", frame: CGRect(x: -1354, y: 457, width: 566, height: 263), isFrontmostApp: false, zOrderIndex: 3),
            DiscoveredWindow(id: "grok", processIdentifier: 5, bundleIdentifier: "com.example.grok", appDisplayName: "Grok", disambiguationLabel: "Grok", frame: CGRect(x: -1354, y: 720, width: 566, height: 262), isFrontmostApp: false, zOrderIndex: 4),
            DiscoveredWindow(id: "wrk", processIdentifier: 6, bundleIdentifier: "com.workpuls.agent", appDisplayName: "Workpuls", disambiguationLabel: "Workpuls", frame: CGRect(x: -787, y: 457, width: 787, height: 525), isFrontmostApp: false, zOrderIndex: 5),
        ]

        let draft = try XCTUnwrap(
            ScreenArrangementCapture.captureDraft(from: windows, on: dell, profile: .work, layoutName: "Dell Desk")
        )
        XCTAssertNoThrow(try LayoutValidator.validate(draft))
        XCTAssertEqual(draft.zones.count, 6)

        func zone(for appName: String) -> LayoutZone? {
            draft.zones.first { ZonePartitionEngine.assignedApp(forZone: $0.id, in: draft)?.displayName == appName }
        }
        let safZ = try XCTUnwrap(zone(for: "Safari"))
        let pagZ = try XCTUnwrap(zone(for: "Pages"))
        let fndZ = try XCTUnwrap(zone(for: "Finder"))
        let trmZ = try XCTUnwrap(zone(for: "Terminal"))
        let grkZ = try XCTUnwrap(zone(for: "Grok"))
        let wrkZ = try XCTUnwrap(zone(for: "Workpuls"))

        XCTAssertLessThan(safZ.rect.y + safZ.rect.height * 0.5, 0.5)
        XCTAssertLessThan(safZ.rect.x + safZ.rect.width * 0.5, 0.5)
        XCTAssertLessThan(pagZ.rect.y + pagZ.rect.height * 0.5, 0.5)
        XCTAssertGreaterThan(pagZ.rect.x + pagZ.rect.width * 0.5, 0.6)
        XCTAssertGreaterThan(fndZ.rect.y + fndZ.rect.height * 0.5, 0.5)
        XCTAssertLessThan(fndZ.rect.x + fndZ.rect.width * 0.5, 0.3)
        XCTAssertLessThan(trmZ.rect.y + trmZ.rect.height * 0.5, grkZ.rect.y + grkZ.rect.height * 0.5)
        XCTAssertGreaterThan(wrkZ.rect.x + wrkZ.rect.width * 0.5, 0.6)
        XCTAssertGreaterThan(wrkZ.rect.y + wrkZ.rect.height * 0.5, 0.5)
    }
}
