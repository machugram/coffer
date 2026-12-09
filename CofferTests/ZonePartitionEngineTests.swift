import XCTest
@testable import Coffer

final class ZonePartitionEngineTests: XCTestCase {
    func testSplitAndRemoveMaintainGaplessPartition() throws {
        var layout = SavedLayout.starterTwoColumn()
        let newZoneID = try XCTUnwrap(
            ZonePartitionEngine.splitZone(in: &layout, zoneID: "zone-right", axis: .horizontal, ratio: 0.5)
        )
        XCTAssertEqual(layout.zones.count, 3)
        XCTAssertNoThrow(try LayoutValidator.validate(layout))

        // Removing the newly split bottom-right zone expands top-right back to full height.
        XCTAssertTrue(ZonePartitionEngine.removeZone(in: &layout, zoneID: newZoneID))
        XCTAssertEqual(layout.zones.count, 2)
        XCTAssertNoThrow(try LayoutValidator.validate(layout))
    }

    func testNudgeSharedEdgeMaintainsGaplessPartitionAndRespectsMinimumSize() throws {
        var layout = SavedLayout.starterThreeZone()

        // Nudge the right edge of the main zone (+10% wider).
        XCTAssertTrue(
            ZonePartitionEngine.nudgeEdge(in: &layout, zoneID: "zone-main", edge: .right, delta: 0.10)
        )
        XCTAssertEqual(layout.zones[0].rect.width, 0.70, accuracy: 1e-6)
        XCTAssertNoThrow(try LayoutValidator.validate(layout))

        // Attempting to nudge past minimum zone width clamps safely and stays valid.
        _ = ZonePartitionEngine.nudgeEdge(in: &layout, zoneID: "zone-main", edge: .right, delta: 0.80)
        XCTAssertNoThrow(try LayoutValidator.validate(layout))
    }

    func testAllPresetsAreValidGaplessPartitions() throws {
        var layout = SavedLayout.starterTwoColumn()
        for preset in LayoutPreset.allCases {
            ZonePartitionEngine.applyPreset(preset, to: &layout)
            XCTAssertNoThrow(try LayoutValidator.validate(layout), "Preset \(preset.rawValue) failed validation")
        }
    }

    func testAssigningAppMovesItBetweenZonesWithoutDuplicating() throws {
        var layout = SavedLayout.starterThreeZone()
        let safari = AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari")
        let terminal = AssignedApp(bundleIdentifier: "com.apple.Terminal", displayName: "Terminal")

        ZonePartitionEngine.assignApp(safari, toZone: "zone-main", in: &layout)
        ZonePartitionEngine.assignApp(terminal, toZone: "zone-top-right", in: &layout)
        XCTAssertEqual(ZonePartitionEngine.assignedApp(forZone: "zone-main", in: layout), safari)

        // Assigning Safari to `zone-bottom-right` clears `zone-main` automatically (one zone per app).
        ZonePartitionEngine.assignApp(safari, toZone: "zone-bottom-right", in: &layout)
        XCTAssertNil(ZonePartitionEngine.assignedApp(forZone: "zone-main", in: layout))
        XCTAssertEqual(ZonePartitionEngine.assignedApp(forZone: "zone-bottom-right", in: layout), safari)
        XCTAssertNoThrow(try LayoutValidator.validate(layout))
    }

    func testSidecarSizedTargetShrinksBeforeTheMove() {
        let macWindow = CGRect(x: 0, y: 25, width: 1512, height: 950)
        let sidecarZone = CGRect(x: 1512, y: 0, width: 633, height: 640)

        XCTAssertTrue(DisplayGeometry.shouldShrinkBeforeMove(current: macWindow, target: sidecarZone))
        XCTAssertFalse(
            DisplayGeometry.shouldShrinkBeforeMove(
                current: CGRect(x: 0, y: 0, width: 400, height: 500),
                target: CGRect(x: 1512, y: 0, width: 633, height: 640)
            )
        )
        XCTAssertFalse(DisplayGeometry.shouldShrinkBeforeMove(current: nil, target: sidecarZone))
    }

    func testWindowGapPointsAppliesUniformOuterMarginsAndInnerGutter() {
        let usable = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let leftZone = NormalizedRect(x: 0, y: 0, width: 0.5, height: 1.0)
        let rightZone = NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 1.0)

        let leftRect = DisplayGeometry.screenRect(for: leftZone, in: usable, gapPoints: 10)
        let rightRect = DisplayGeometry.screenRect(for: rightZone, in: usable, gapPoints: 10)

        // Outer margins are 10pt; inner gutter between leftRect.maxX (495) and rightRect.minX (505) is also 10pt.
        XCTAssertEqual(leftRect, CGRect(x: 10, y: 10, width: 485, height: 780))
        XCTAssertEqual(rightRect, CGRect(x: 505, y: 10, width: 485, height: 780))
        XCTAssertEqual(rightRect.minX - leftRect.maxX, 10)
    }

    func testSwapAndRotateZoneAssignmentsClockwise() throws {
        var layout = SavedLayout.starterThreeZone()
        let safari = AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari")
        let cursor = AssignedApp(bundleIdentifier: "com.todesktop.230313mzl4w4u92", displayName: "Cursor")
        let terminal = AssignedApp(bundleIdentifier: "com.apple.Terminal", displayName: "Terminal")

        ZonePartitionEngine.assignApp(safari, toZone: "zone-main", in: &layout)
        ZonePartitionEngine.assignApp(cursor, toZone: "zone-top-right", in: &layout)
        ZonePartitionEngine.assignApp(terminal, toZone: "zone-bottom-right", in: &layout)

        // Swap Main and Top Right
        ZonePartitionEngine.swapAssignments(firstZoneID: "zone-main", secondZoneID: "zone-top-right", in: &layout)
        XCTAssertEqual(ZonePartitionEngine.assignedApp(forZone: "zone-main", in: layout), cursor)
        XCTAssertEqual(ZonePartitionEngine.assignedApp(forZone: "zone-top-right", in: layout), safari)

        // Rotate clockwise: Main (Cursor) -> Top Right (Cursor), Top Right (Safari) -> Bottom Right (Safari), Bottom Right (Terminal) -> Main (Terminal)
        XCTAssertTrue(ZonePartitionEngine.rotateAssignmentsClockwise(in: &layout))
        XCTAssertEqual(ZonePartitionEngine.assignedApp(forZone: "zone-main", in: layout), terminal)
        XCTAssertEqual(ZonePartitionEngine.assignedApp(forZone: "zone-top-right", in: layout), cursor)
        XCTAssertEqual(ZonePartitionEngine.assignedApp(forZone: "zone-bottom-right", in: layout), safari)
        XCTAssertNoThrow(try LayoutValidator.validate(layout))
    }

    @MainActor
    func testDeleteKeyCommandInLayoutEditorDeletesSelectedZoneAndSelectsExpandingNeighbor() throws {
        let editor = LayoutEditorViewModel(
            initialLayout: .starterThreeZone(),
            displays: [.builtInPreview],
            initialTrayApps: []
        )
        XCTAssertEqual(editor.draft.zones.count, 3)

        // Select bottom-right zone and press Delete.
        editor.selectZone(id: "zone-bottom-right")
        XCTAssertTrue(editor.handleDeleteKeyCommand())
        XCTAssertEqual(editor.draft.zones.count, 2)
        // Top-right neighbor expanded to fill bottom-right and is now selected for seamless sequential editing.
        XCTAssertEqual(editor.selectedZone?.id, "zone-top-right")
        XCTAssertEqual(editor.selectedZone?.rect.height ?? 0, 1.0, accuracy: 1e-6)
        XCTAssertNotNil(editor.statusBanner)
        XCTAssertNil(editor.errorBanner)
        XCTAssertNoThrow(try LayoutValidator.validate(editor.draft))

        // Press Delete again to remove the right column; main zone expands to 100% width and becomes selected.
        XCTAssertTrue(editor.handleDeleteKeyCommand())
        XCTAssertEqual(editor.draft.zones.count, 1)
        XCTAssertEqual(editor.selectedZone?.id, "zone-main")
        XCTAssertEqual(editor.selectedZone?.rect.width ?? 0, 1.0, accuracy: 1e-6)
        XCTAssertNoThrow(try LayoutValidator.validate(editor.draft))

        // Pressing Delete on the last remaining zone consumes the shortcut cleanly and surfaces a clear error banner.
        XCTAssertTrue(editor.handleDeleteKeyCommand())
        XCTAssertEqual(editor.draft.zones.count, 1)
        XCTAssertEqual(editor.errorBanner, "Cannot remove the only remaining zone.")
    }

    @MainActor
    func testDeleteKeyCommandRespectsTextFieldEditingAndModalState() {
        let editor = LayoutEditorViewModel(
            initialLayout: .starterThreeZone(),
            displays: [.builtInPreview],
            initialTrayApps: []
        )
        editor.selectZone(id: "zone-top-right")

        // While typing in a TextField or showing a modal sheet/popover, Delete key must NOT delete the selected zone.
        XCTAssertFalse(editor.handleDeleteKeyCommand(isEditingTextField: true))
        XCTAssertEqual(editor.draft.zones.count, 3)

        XCTAssertFalse(editor.handleDeleteKeyCommand(isModalPresented: true))
        XCTAssertEqual(editor.draft.zones.count, 3)

        // Verify hardware key recognition for Backspace (51), Forward Delete (117 + .function), and Cmd+Delete.
        XCTAssertTrue(
            LayoutEditorViewModel.isDeleteZoneKeyEvent(
                keyCode: 51,
                charactersIgnoringModifiers: "\u{7F}",
                modifierFlags: []
            )
        )
        XCTAssertTrue(
            LayoutEditorViewModel.isDeleteZoneKeyEvent(
                keyCode: 117,
                charactersIgnoringModifiers: "\u{F728}",
                modifierFlags: [.function]
            )
        )
        XCTAssertTrue(
            LayoutEditorViewModel.isDeleteZoneKeyEvent(
                keyCode: 51,
                charactersIgnoringModifiers: "\u{7F}",
                modifierFlags: [.command]
            )
        )
        // Option+Delete (word delete in text editing) and regular letter keys should not trigger zone deletion.
        XCTAssertFalse(
            LayoutEditorViewModel.isDeleteZoneKeyEvent(
                keyCode: 51,
                charactersIgnoringModifiers: "\u{7F}",
                modifierFlags: [.option]
            )
        )
        XCTAssertFalse(
            LayoutEditorViewModel.isDeleteZoneKeyEvent(
                keyCode: 0,
                charactersIgnoringModifiers: "a",
                modifierFlags: []
            )
        )
    }

    func testRemoveZonePrefersDirectSplitSiblingAndHandlesPinwheelOverhang() throws {
        // 1) Start with 2x2 grid, split top-right vertically, then delete the left half of top-right.
        // It should merge cleanly into its single right sibling rather than expanding both left-column zones.
        var grid = SavedLayout.starterTwoColumn()
        ZonePartitionEngine.applyPreset(.grid2x2, to: &grid)
        let splitRightID = try XCTUnwrap(
            ZonePartitionEngine.splitZone(in: &grid, zoneID: "zone-2", axis: .vertical, ratio: 0.5)
        )
        XCTAssertEqual(grid.zones.count, 5)
        XCTAssertTrue(ZonePartitionEngine.removeZone(in: &grid, zoneID: "zone-2"))
        XCTAssertEqual(grid.zones.count, 4)
        let restoredTopRight = try XCTUnwrap(grid.zones.first(where: { $0.id == splitRightID }))
        XCTAssertEqual(restoredTopRight.rect, NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 0.5))
        XCTAssertNoThrow(try LayoutValidator.validate(grid))

        // 2) Construct a 5-zone pinwheel layout where the center zone has overhanging neighbors on all 4 sides.
        var pinwheel = SavedLayout.starterTwoColumn()
        pinwheel.zones = [
            LayoutZone(id: "top", label: "Top", order: 0, rect: NormalizedRect(x: 0.0, y: 0.0, width: 0.7, height: 0.3)),
            LayoutZone(id: "right", label: "Right", order: 1, rect: NormalizedRect(x: 0.7, y: 0.0, width: 0.3, height: 0.7)),
            LayoutZone(id: "bottom", label: "Bottom", order: 2, rect: NormalizedRect(x: 0.3, y: 0.7, width: 0.7, height: 0.3)),
            LayoutZone(id: "left", label: "Left", order: 3, rect: NormalizedRect(x: 0.0, y: 0.3, width: 0.3, height: 0.7)),
            LayoutZone(id: "center", label: "Center", order: 4, rect: NormalizedRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)),
        ]
        XCTAssertNoThrow(try LayoutValidator.validate(pinwheel))
        XCTAssertTrue(ZonePartitionEngine.removeZone(in: &pinwheel, zoneID: "center"))
        XCTAssertEqual(pinwheel.zones.count, 4)
        XCTAssertNoThrow(try LayoutValidator.validate(pinwheel))
    }

    func testCanvasDropHitsTheZoneUnderThePointer() {
        let columns = SavedLayout.starterTwoColumn().zones
        XCTAssertEqual(
            ZonePartitionEngine.zoneID(atNormalizedX: 0.25, y: 0.4, in: columns),
            "zone-left"
        )
        XCTAssertEqual(
            ZonePartitionEngine.zoneID(atNormalizedX: 0.75, y: 0.4, in: columns),
            "zone-right"
        )
        XCTAssertEqual(
            ZonePartitionEngine.zoneID(atNormalizedX: 0.5, y: 0.1, in: columns),
            "zone-right"
        )

        let stack = SavedLayout.starterThreeZone().zones
        XCTAssertEqual(ZonePartitionEngine.zoneID(atNormalizedX: 0.2, y: 0.8, in: stack), "zone-main")
        XCTAssertEqual(ZonePartitionEngine.zoneID(atNormalizedX: 0.8, y: 0.2, in: stack), "zone-top-right")
        XCTAssertEqual(ZonePartitionEngine.zoneID(atNormalizedX: 0.8, y: 0.8, in: stack), "zone-bottom-right")
        XCTAssertEqual(ZonePartitionEngine.zoneID(atNormalizedX: 1, y: 1, in: stack), "zone-bottom-right")
        XCTAssertNil(ZonePartitionEngine.zoneID(atNormalizedX: -0.1, y: 0.5, in: stack))
    }

    func testApplyPresetPreservesWindowTitleHintsAndLaunchTargets() throws {
        var layout = SavedLayout.starterTwoColumn()
        let cursor = AssignedApp(bundleIdentifier: "com.todesktop.230313mzl4w4u92", displayName: "Cursor")
        ZonePartitionEngine.assignApp(
            cursor,
            toZone: "zone-left",
            windowTitleHint: "door",
            launchTarget: "~/Projects/door",
            in: &layout
        )
        ZonePartitionEngine.assignApp(
            cursor,
            toZone: "zone-right",
            windowTitleHint: "api",
            launchTarget: "~/Projects/api",
            in: &layout
        )

        ZonePartitionEngine.applyPreset(.threeColumns, to: &layout)

        XCTAssertNoThrow(try LayoutValidator.validate(layout))
        let first = try XCTUnwrap(ZonePartitionEngine.assignment(forZone: "zone-1", in: layout))
        let second = try XCTUnwrap(ZonePartitionEngine.assignment(forZone: "zone-2", in: layout))
        XCTAssertEqual(first.windowTitleHint, "door")
        XCTAssertEqual(first.launchTarget, "~/Projects/door")
        XCTAssertEqual(second.windowTitleHint, "api")
        XCTAssertEqual(second.launchTarget, "~/Projects/api")
    }
}
