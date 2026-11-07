import XCTest
@testable import Tidy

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
}
