import Foundation
import XCTest
@testable import Coffer

final class LayoutValidationAndStoreTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("CofferTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    // MARK: - Validation

    func testStarterLayoutsAreValidGaplessPartitions() throws {
        XCTAssertNoThrow(try LayoutValidator.validate(.starterTwoColumn()))
        XCTAssertNoThrow(try LayoutValidator.validate(.starterThreeZone()))
    }

    func testRejectsOverlappingZones() {
        var layout = SavedLayout.starterTwoColumn()
        layout.zones[0].rect = NormalizedRect(x: 0, y: 0, width: 0.65, height: 1)
        layout.zones[1].rect = NormalizedRect(x: 0.50, y: 0, width: 0.50, height: 1)

        XCTAssertThrowsError(try LayoutValidator.validate(layout)) { error in
            XCTAssertEqual(
                error as? LayoutValidationError,
                .overlappingZones(firstZoneID: "zone-left", secondZoneID: "zone-right")
            )
        }
    }

    func testRejectsGappedZonesThatDoNotCoverDisplay() {
        var layout = SavedLayout.starterTwoColumn()
        layout.zones[0].rect = NormalizedRect(x: 0, y: 0, width: 0.45, height: 1)
        layout.zones[1].rect = NormalizedRect(x: 0.55, y: 0, width: 0.45, height: 1)

        XCTAssertThrowsError(try LayoutValidator.validate(layout)) { error in
            guard case .incompleteDisplayCoverage? = error as? LayoutValidationError else {
                XCTFail("Expected incompleteDisplayCoverage, got \(error)")
                return
            }
        }
    }

    func testRejectsDuplicateAppAcrossZones() {
        var layout = SavedLayout.starterTwoColumn()
        let safari = AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari")
        layout.assignments = [
            AppAssignment(zoneID: "zone-left", app: safari),
            AppAssignment(zoneID: "zone-right", app: safari),
        ]

        XCTAssertThrowsError(try LayoutValidator.validate(layout)) { error in
            XCTAssertEqual(
                error as? LayoutValidationError,
                .duplicateAppAssignment(bundleIdentifier: "com.apple.Safari")
            )
        }
    }

    func testAllowsSameAppInMultipleZonesWhenDisambiguatedByWindowTitleHint() throws {
        var layout = SavedLayout.starterTwoColumn()
        let cursor = AssignedApp(bundleIdentifier: "com.todesktop.230313mzl4w4u92", displayName: "Cursor")
        ZonePartitionEngine.assignApp(cursor, toZone: "zone-left", windowTitleHint: "door", in: &layout)
        ZonePartitionEngine.assignApp(cursor, toZone: "zone-right", windowTitleHint: "client-api", in: &layout)

        XCTAssertEqual(layout.assignments.count, 2)
        XCTAssertNoThrow(try LayoutValidator.validate(layout))

        // Duplicate identical hints for the same app are still rejected.
        var duplicateHintsLayout = layout
        duplicateHintsLayout.assignments[1].windowTitleHint = "DOOR"
        XCTAssertThrowsError(try LayoutValidator.validate(duplicateHintsLayout)) { error in
            XCTAssertEqual(
                error as? LayoutValidationError,
                .duplicateAppAssignment(bundleIdentifier: "com.todesktop.230313mzl4w4u92")
            )
        }
    }

    // MARK: - Config store persistence & dotfiles behavior

    func testCreateRenameDuplicateDeleteRoundTrip() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        var snapshot = try store.loadOrBootstrap(seedStarterLayouts: false)
        XCTAssertTrue(snapshot.layouts.isEmpty)

        let created = SavedLayout.starterThreeZone(id: "coding", name: "Coding")
        snapshot = try store.saveLayout(created, in: snapshot)
        XCTAssertEqual(snapshot.layouts.map(\.name), ["Coding"])

        snapshot = try store.renameLayout(id: "coding", to: "Deep Work", in: snapshot)
        XCTAssertEqual(snapshot.layouts.map(\.name), ["Deep Work"])

        snapshot = try store.duplicateLayout(id: "coding", newID: "coding-copy", in: snapshot)
        XCTAssertEqual(snapshot.layouts.map(\.name), ["Deep Work", "Deep Work Copy"])

        // Reload in a brand-new store instance (simulates app quit/relaunch).
        let reloadedStore = CofferConfigStore(preferredRootURL: tempRoot)
        let reloaded = try reloadedStore.loadOrBootstrap(seedStarterLayouts: false)
        XCTAssertEqual(reloaded.layouts.map(\.id), ["coding", "coding-copy"])
        XCTAssertEqual(reloaded.layouts.map(\.name), ["Deep Work", "Deep Work Copy"])

        let afterDelete = try reloadedStore.deleteLayout(id: "coding", in: reloaded)
        XCTAssertEqual(afterDelete.layouts.map(\.id), ["coding-copy"])
    }

    func testValidExternalEditReloadsWhenCleanAndDefersWhenDirty() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        var snapshot = try store.loadOrBootstrap(seedStarterLayouts: false)
        let layout = SavedLayout.starterTwoColumn(id: "pair", name: "Pair")
        snapshot = try store.saveLayout(layout, in: snapshot)

        // Simulate external dotfiles edit on disk.
        var editedOnDisk = layout
        editedOnDisk.name = "Pairing"
        let data = try CofferConfigStore.makeEncoder().encode(editedOnDisk)
        let fileURL = store.layoutsDirectoryURL.appendingPathComponent("pair.json")
        try data.write(to: fileURL, options: [.atomic])

        // When dirty, reload defers so user doesn't lose in-memory edits.
        XCTAssertEqual(store.reloadIfChangedOnDisk(isEditorDirty: true), .deferredBecauseEditorDirty)

        // Force or clean reload picks up the external change.
        let reloaded = try store.forceReloadFromDisk()
        XCTAssertEqual(reloaded.layouts.first?.name, "Pairing")
    }

    func testInvalidExternalEditKeepsLastKnownGood() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        var snapshot = try store.loadOrBootstrap(seedStarterLayouts: false)
        let layout = SavedLayout.starterTwoColumn(id: "valid", name: "Valid")
        snapshot = try store.saveLayout(layout, in: snapshot)

        // Corrupt the layout file on disk with overlapping zones.
        let fileURL = store.layoutsDirectoryURL.appendingPathComponent("valid.json")
        try Data("{ not valid json".utf8).write(to: fileURL, options: [.atomic])

        let outcome = store.reloadIfChangedOnDisk(isEditorDirty: false)
        guard case .rejectedInvalidExternalEdit = outcome else {
            XCTFail("Expected rejectedInvalidExternalEdit, got \(outcome)")
            return
        }

        XCTAssertEqual(store.lastKnownGood?.layouts.map(\.name), ["Valid"])

        let restored = try store.restoreLastKnownGoodToDisk()
        XCTAssertEqual(restored?.layouts.map(\.name), ["Valid"])
        XCTAssertEqual(try store.forceReloadFromDisk().layouts.map(\.name), ["Valid"])
    }

    func testStandaloneExportAndImportCreatesNewIDAndRejectsNameCollision() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        var snapshot = try store.loadOrBootstrap(seedStarterLayouts: false)
        let original = SavedLayout.starterTwoColumn(id: "orig", name: "Writer")
        snapshot = try store.saveLayout(original, in: snapshot)

        let exportedData = try store.encodeExportedLayout(original)

        // Importing without renaming collides with existing "Writer".
        XCTAssertThrowsError(
            try store.importExportedLayout(from: exportedData, newID: "imported", in: snapshot)
        ) { error in
            XCTAssertEqual(error as? ConfigStoreError, .invalidImportNameCollision("Writer"))
        }

        // Importing with a new name succeeds and assigns the new ID.
        snapshot = try store.importExportedLayout(
            from: exportedData,
            overrideName: "Writer Imported",
            newID: "imported",
            in: snapshot
        )
        XCTAssertEqual(snapshot.layouts.map(\.id), ["orig", "imported"])
        XCTAssertEqual(snapshot.layouts.map(\.name), ["Writer", "Writer Imported"])
    }
}
