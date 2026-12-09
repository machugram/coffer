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

    func testDisplayRoleCodableRoundTripAndLegacyDecode() throws {
        let encoder = CofferConfigStore.makeEncoder()
        let decoder = CofferConfigStore.makeDecoder()

        let roles: [(DisplayRole, String)] = [
            (.main, "\"main\""),
            (.left(1), "\"left\""),
            (.left(2), "\"left-2\""),
            (.right(1), "\"right\""),
            (.above(1), "\"above\""),
            (.below(2), "\"below-2\""),
        ]
        for (role, expectedJSON) in roles {
            let encoded = try String(data: encoder.encode(role), encoding: .utf8)
            XCTAssertEqual(encoded, expectedJSON)
            let decoded = try decoder.decode(DisplayRole.self, from: Data(expectedJSON.utf8))
            XCTAssertEqual(decoded, role)
        }

        XCTAssertEqual(try decoder.decode(DisplayRole.self, from: Data("\"left-1\"".utf8)), .left(1))

        // Legacy DisplayReference JSON without "role" decodes cleanly with role == nil.
        let legacyJSON = """
        {
          "displayUUID": "legacy-uuid",
          "localizedName": "Studio Display",
          "pixelHeight": 2880,
          "pixelWidth": 5120,
          "scaleFactor": 2
        }
        """
        let legacyRef = try decoder.decode(DisplayReference.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(legacyRef.displayUUID, "legacy-uuid")
        XCTAssertNil(legacyRef.role)
    }

    func testExportStripsRememberedFallbackAndEnrichesMissingRoles() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        let mainDisplay = ConnectedDisplay(
            reference: DisplayReference(
                displayUUID: "alice-main-uuid",
                localizedName: "Built-in Retina Display",
                pixelWidth: 3024,
                pixelHeight: 1964,
                scaleFactor: 2.0
            ),
            usableFrame: CGRect(x: 0, y: 25, width: 1512, height: 957),
            fullFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            appKitFrame: CGRect(x: 0, y: 0, width: 1512, height: 982)
        )
        let rightDisplay = ConnectedDisplay(
            reference: DisplayReference(
                displayUUID: "alice-right-uuid",
                localizedName: "Dell U2723QE",
                pixelWidth: 3840,
                pixelHeight: 2160,
                scaleFactor: 2.0
            ),
            usableFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1055),
            fullFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
            appKitFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        )

        var layout = SavedLayout.starterTwoColumn(id: "shared", name: "Shared Desk", display: rightDisplay.reference)
        layout.setTargetDisplay(mainDisplay.reference, for: .regular)
        layout.setTargetDisplay(rightDisplay.reference, for: .work)
        layout.setRememberedFallback(mainDisplay.reference, for: .work)
        layout.secondaryScreenSlices = [
            DisplayScreenSlice(
                display: mainDisplay.reference,
                zones: SavedLayout.starterTwoColumn().zones,
                assignments: []
            ),
        ]

        let exportedData = try store.encodeExportedLayout(layout, connectedDisplays: [rightDisplay, mainDisplay])
        let rawExported = try XCTUnwrap(String(data: exportedData, encoding: .utf8))
        XCTAssertFalse(rawExported.contains("displayUUID"))
        XCTAssertFalse(rawExported.contains("rememberedDisplayFallback"))
        XCTAssertFalse(rawExported.contains("exportedAt"))
        XCTAssertFalse(rawExported.contains("pixelWidth"))
        XCTAssertFalse(rawExported.contains("schemaVersion"))

        let decodedDoc = try CofferConfigStore.makeDecoder().decode(PortableLayoutDocument.self, from: exportedData)
        XCTAssertEqual(decodedDoc.display, .right(1))
        XCTAssertEqual(decodedDoc.setupDisplays, PortableSetupDisplays(regular: .main, work: .right(1)))
        XCTAssertEqual(decodedDoc.extraDisplays?.first?.display, .main)

        var snapshot = try store.loadOrBootstrap(seedStarterLayouts: false)
        snapshot = try store.importExportedLayout(
            from: exportedData,
            overrideName: "Shared Desk Imported",
            newID: "shared-imported",
            in: snapshot
        )
        let imported = try XCTUnwrap(snapshot.layouts.first(where: { $0.id == "shared-imported" }))
        XCTAssertEqual(imported.targetDisplay.role, .right(1))
        XCTAssertEqual(imported.setupDisplays?.regularDisplay?.role, .main)
        XCTAssertEqual(imported.setupDisplays?.workDisplay?.role, .right(1))
        XCTAssertNil(imported.rememberedDisplayFallback)
        XCTAssertNil(imported.setupDisplays?.regularRememberedFallback)
        XCTAssertNil(imported.setupDisplays?.workRememberedFallback)
        XCTAssertEqual(imported.secondaryScreenSlices?.first?.display.role, .main)
    }

    func testImportStripsConflictingShortcutAndTrimsWhitespaceCollision() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        var snapshot = try store.loadOrBootstrap(seedStarterLayouts: false)

        var existing = SavedLayout.starterTwoColumn(id: "coding", name: "Coding")
        existing.shortcut = KeyboardShortcutBinding(chord: "opt+cmd+1")
        snapshot = try store.saveLayout(existing, in: snapshot)

        var incoming = SavedLayout.starterTwoColumn(id: "other", name: "  Coding  ")
        incoming.shortcut = KeyboardShortcutBinding(chord: "opt+cmd+1")
        let data = try store.encodeExportedLayout(incoming)

        // Trimmed name collides with "Coding".
        XCTAssertThrowsError(
            try store.importExportedLayout(from: data, newID: "imported-other", in: snapshot)
        ) { error in
            XCTAssertEqual(error as? ConfigStoreError, .invalidImportNameCollision("Coding"))
        }

        // Conflicting shortcut is stripped on import.
        snapshot = try store.importExportedLayout(
            from: data,
            overrideName: "Coding Copy",
            newID: "imported-other",
            in: snapshot
        )
        let imported = try XCTUnwrap(snapshot.layouts.first(where: { $0.id == "imported-other" }))
        XCTAssertNil(imported.shortcut)
    }

    func testDuplicateLayoutIDOnDiskThrowsDuplicateLayoutIDError() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        var snapshot = try store.loadOrBootstrap(seedStarterLayouts: false)
        snapshot = try store.saveLayout(.starterTwoColumn(id: "dup-id", name: "First"), in: snapshot)

        let second = SavedLayout.starterTwoColumn(id: "dup-id", name: "Second")
        let data = try CofferConfigStore.makeEncoder().encode(second)
        try data.write(to: store.layoutsDirectoryURL.appendingPathComponent("second.json"), options: [.atomic])

        XCTAssertThrowsError(try store.forceReloadFromDisk()) { error in
            XCTAssertEqual(error as? LayoutValidationError, .duplicateLayoutID("dup-id"))
        }
    }

    /// A config that fails to load must never be overwritten by the in-memory fallback library,
    /// or each launch adds another starter layout and wipes `layoutOrder` and preferences.
    func testUnreadableConfigOnDiskIsNeverOverwrittenByFallback() throws {
        let seed = CofferConfigStore(preferredRootURL: tempRoot)
        var snapshot = try seed.loadOrBootstrap(seedStarterLayouts: false)
        snapshot = try seed.saveLayout(.starterThreeZone(id: "kept", name: "Main + stack"), in: snapshot)
        let duplicate = try CofferConfigStore.makeEncoder()
            .encode(SavedLayout.starterThreeZone(id: "stray", name: "Main + stack"))
        try duplicate.write(to: seed.layoutsDirectoryURL.appendingPathComponent("stray.json"), options: [.atomic])
        let configBefore = try Data(contentsOf: seed.configFileURL)

        let relaunched = CofferConfigStore(preferredRootURL: tempRoot)
        XCTAssertThrowsError(try relaunched.loadOrBootstrap())

        let fallback = CofferLibrarySnapshot(
            config: CofferConfig(),
            layouts: [.starterThreeZone(id: "fallback")],
            rootURL: relaunched.rootURL,
            isUsingFallbackLocation: false
        )
        XCTAssertThrowsError(try relaunched.savePreferences(CofferPreferences(), in: fallback)) { error in
            XCTAssertEqual(error as? ConfigStoreError, .unreadableConfigOnDisk)
        }
        XCTAssertEqual(try Data(contentsOf: relaunched.configFileURL), configBefore)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: relaunched.layoutsDirectoryURL.appendingPathComponent("fallback.json").path
        ))

        // Once the user fixes the files, a reload succeeds and saving works again.
        try FileManager.default.removeItem(at: relaunched.layoutsDirectoryURL.appendingPathComponent("stray.json"))
        guard case .reloaded(let repaired) = relaunched.reloadIfChangedOnDisk() else {
            return XCTFail("Expected the repaired config to reload")
        }
        XCTAssertNoThrow(try relaunched.savePreferences(repaired.config.preferences, in: repaired))
    }

    func testCleanPortableFormatHandWrittenImportAndLegacyCompatibility() throws {
        let store = CofferConfigStore(preferredRootURL: tempRoot)
        var snapshot = try store.loadOrBootstrap(seedStarterLayouts: false)

        // 1. Minimal hand-written clean .coffer.json snippet imports cleanly.
        let cleanJSON = Data("""
        {
          "name": "Dev Desk",
          "display": "main",
          "shortcut": "opt+cmd+2",
          "gap": 6,
          "zones": [
            {
              "label": "Left",
              "rect": [0, 0, 0.6, 1.0],
              "app": "Visual Studio Code",
              "bundleId": "com.microsoft.VSCode",
              "windowTitle": "door",
              "open": "~/Documents/door"
            },
            {
              "label": "Right",
              "rect": [0.6, 0, 0.4, 1.0],
              "app": "Safari",
              "bundleId": "com.apple.Safari",
              "blocked": true
            }
          ]
        }
        """.utf8)

        snapshot = try store.importExportedLayout(from: cleanJSON, newID: "clean-desk", in: snapshot)
        let importedClean = try XCTUnwrap(snapshot.layouts.first(where: { $0.id == "clean-desk" }))
        try LayoutValidator.validate(importedClean)
        XCTAssertEqual(importedClean.name, "Dev Desk")
        XCTAssertEqual(importedClean.targetDisplay.role, .main)
        XCTAssertEqual(importedClean.shortcut?.chord, "opt+cmd+2")
        XCTAssertEqual(importedClean.windowGapPoints, 6)
        XCTAssertEqual(importedClean.zones.count, 2)
        XCTAssertEqual(importedClean.zones[0].label, "Left")
        XCTAssertEqual(importedClean.zones[1].isScreenBlocked, true)
        XCTAssertEqual(importedClean.assignments.count, 2)
        XCTAssertEqual(importedClean.assignments[0].app.bundleIdentifier, "com.microsoft.VSCode")
        XCTAssertEqual(importedClean.assignments[0].windowTitleHint, "door")
        XCTAssertEqual(importedClean.assignments[0].launchTarget, "~/Documents/door")

        // 2. Legacy ExportedLayoutDocument with nested {"chord": "..."} shortcut still imports cleanly.
        var legacyInner = SavedLayout.starterTwoColumn(id: "old-id", name: "Legacy Desk")
        legacyInner.shortcut = KeyboardShortcutBinding(chord: "opt+cmd+3")
        let legacyDoc = ExportedLayoutDocument(exportedAt: Date(), layout: legacyInner)
        let legacyData = try CofferConfigStore.makeEncoder().encode(legacyDoc)
        // Confirm nested object shortcut format also decodes even when hand-constructed.
        let legacyString = try XCTUnwrap(String(data: legacyData, encoding: .utf8))
        let legacyWithNestedChord = legacyString.replacingOccurrences(
            of: "\"shortcut\" : \"opt+cmd+3\"",
            with: "\"shortcut\" : { \"chord\" : \"opt+cmd+3\" }"
        )
        snapshot = try store.importExportedLayout(
            from: Data(legacyWithNestedChord.utf8),
            newID: "legacy-imported",
            in: snapshot
        )
        let importedLegacy = try XCTUnwrap(snapshot.layouts.first(where: { $0.id == "legacy-imported" }))
        XCTAssertEqual(importedLegacy.name, "Legacy Desk")
        XCTAssertEqual(importedLegacy.shortcut?.chord, "opt+cmd+3")

        // 3. KeyboardShortcutBinding encodes as a plain JSON string and decodes both forms.
        let encoder = CofferConfigStore.makeEncoder()
        let decoder = CofferConfigStore.makeDecoder()
        let encodedShortcut = try String(data: encoder.encode(KeyboardShortcutBinding(chord: "opt+cmd+d")), encoding: .utf8)
        XCTAssertEqual(encodedShortcut, "\"opt+cmd+d\"")
        XCTAssertEqual(try decoder.decode(KeyboardShortcutBinding.self, from: Data("\"opt+cmd+d\"".utf8)).chord, "opt+cmd+d")
        XCTAssertEqual(try decoder.decode(KeyboardShortcutBinding.self, from: Data("{\"chord\":\"opt+cmd+d\"}".utf8)).chord, "opt+cmd+d")
    }

    /// Every sample in `site/workspaces` must import cleanly into an empty library, keep its zones and apps,
    /// and not collide with another sample's name, so people can import all of them at once.
    func testExampleWorkspacesImportCleanly() throws {
        let examples = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("site/workspaces", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(at: examples, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".coffer.json") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertFalse(files.isEmpty, "No samples found in \(examples.path)")

        let store = CofferConfigStore(preferredRootURL: tempRoot)
        var library = try store.loadOrBootstrap(seedStarterLayouts: false)
        for file in files {
            let data = try Data(contentsOf: file)
            let portable = try JSONDecoder().decode(PortableLayoutDocument.self, from: data)
            let before = Set(library.layouts.map(\.id))
            library = try store.importExportedLayout(from: data, in: library)
            let imported = try XCTUnwrap(library.layouts.first { !before.contains($0.id) }, file.lastPathComponent)
            XCTAssertEqual(imported.name, portable.name, file.lastPathComponent)
            XCTAssertEqual(imported.zones.count, portable.zones.count, file.lastPathComponent)
            XCTAssertEqual(imported.assignments.count, portable.zones.filter { $0.bundleId != nil }.count, file.lastPathComponent)
            XCTAssertEqual(imported.secondaryScreenSlices?.count ?? 0, portable.extraDisplays?.count ?? 0, file.lastPathComponent)
        }

        let reloaded = try CofferConfigStore(preferredRootURL: tempRoot).loadOrBootstrap()
        XCTAssertEqual(reloaded.layouts.count, files.count)
    }

    /// A fresh install starts with the Research and Inbox samples bundled in the app, apps included.
    func testFreshInstallSeedsBundledResearchAndInbox() throws {
        let seeded = CofferConfigStore.bundledStarterLayouts()
        XCTAssertEqual(seeded.map(\.name), ["Research", "Inbox"])
        XCTAssertEqual(seeded.map(\.assignments.count), [3, 3])

        let snapshot = try CofferConfigStore(preferredRootURL: tempRoot).loadOrBootstrap()
        XCTAssertEqual(snapshot.layouts.map(\.name), ["Research", "Inbox"])
        XCTAssertEqual(Set(snapshot.layouts.map(\.id)).count, 2)
    }

    /// Missing bundled samples fall back to the blank starters instead of an empty library.
    func testMissingBundledStartersFallBackToBlankStarters() {
        let empty = Bundle(for: Self.self)
        XCTAssertEqual(CofferConfigStore.bundledStarterLayouts(bundle: empty).map(\.name), ["Two columns", "Main + stack"])
    }
}
