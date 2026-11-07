import CoreGraphics
import Foundation
import XCTest
@testable import Tidy

@MainActor
final class ApplyPreflightUndoAndShortcutTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("TidyPhase4To6Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    func testPreflightFlagsMissingAndAmbiguousWindowsAndCancelHasNoSideEffects() throws {
        let store = TidyConfigStore(preferredRootURL: tempRoot)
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
        XCTAssertEqual(plan.plannedMoveCount, 1) // Only Safari moves until user selects a Terminal window
        XCTAssertEqual(plan.missingApps.map(\.displayName), ["Notes"])
        XCTAssertEqual(plan.unresolvedAmbiguousApps.map(\.displayName), ["Terminal"])

        // Cancel has zero side effects on windows.
        state.cancelApplyPreflight()
        XCTAssertNil(state.activePreflightPlan)
        XCTAssertTrue(fake.movedFrames.isEmpty)
    }

    func testConfirmPreflightAppliesSelectedAmbiguousWindowAndUndoRestoresPriorGeometry() throws {
        let store = TidyConfigStore(preferredRootURL: tempRoot)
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
        let store = TidyConfigStore(preferredRootURL: tempRoot)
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
}
