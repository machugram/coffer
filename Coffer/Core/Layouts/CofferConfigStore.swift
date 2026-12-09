import Foundation

/// Snapshot of the validated library loaded from `~/.config/coffer/` (or fallback).
struct CofferLibrarySnapshot: Equatable, Sendable {
    var config: CofferConfig
    var layouts: [SavedLayout]
    var rootURL: URL
    var isUsingFallbackLocation: Bool
}

enum ConfigReloadOutcome: Equatable, Sendable {
    case unchanged
    case reloaded(CofferLibrarySnapshot)
    case deferredBecauseEditorDirty
    case rejectedInvalidExternalEdit(message: String)
}

enum ConfigStoreError: Error, Equatable, LocalizedError, Sendable {
    case duplicateLayoutName(String)
    case layoutNotFound(String)
    case invalidImportNameCollision(String)
    case unreadableConfigOnDisk

    var errorDescription: String? {
        switch self {
        case .duplicateLayoutName(let name):
            return "A layout named '\(name)' already exists."
        case .layoutNotFound(let id):
            return "Layout '\(id)' was not found."
        case .invalidImportNameCollision(let name):
            return "Cannot import layout '\(name)' because a layout with that name already exists."
        case .unreadableConfigOnDisk:
            return "Coffer could not read its config on disk, so it will not save over it. Fix or remove the invalid layout file, then reopen Coffer."
        }
    }
}

/// Manages `~/.config/coffer/` as the single source of truth.
///
/// Format choice (locked in Phase 1):
/// - **JSON** with `.prettyPrinted` + `.sortedKeys` + `.withoutEscapingSlashes` + ISO-8601 dates
///   so zero third-party dependencies are required and git diffs stay deterministic.
/// - **One file per layout** under `layouts/<id>.json` plus `config.json` and `backups/last-known-good/`.
final class CofferConfigStore {
    let rootURL: URL
    let isUsingFallbackLocation: Bool

    var configFileURL: URL { rootURL.appendingPathComponent("config.json", isDirectory: false) }
    var layoutsDirectoryURL: URL { rootURL.appendingPathComponent("layouts", isDirectory: true) }
    var backupsDirectoryURL: URL {
        rootURL
            .appendingPathComponent("backups", isDirectory: true)
            .appendingPathComponent("last-known-good", isDirectory: true)
    }

    private let fileManager: FileManager
    private(set) var lastKnownGood: CofferLibrarySnapshot?
    private var lastObservedSignature: DiskSignature?

    init(
        preferredRootURL: URL? = nil,
        fallbackRootURL: URL? = nil,
        fileManager: FileManager = .default
    ) {
        self.fileManager = fileManager

        let defaultPreferred = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent(ProductIdentity.configDirectoryName, isDirectory: true)

        let defaultFallback = (fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory)
            .appendingPathComponent(ProductIdentity.displayName, isDirectory: true)

        let candidatePreferred = preferredRootURL ?? defaultPreferred
        let candidateFallback = fallbackRootURL ?? defaultFallback

        if Self.ensureWritableDirectory(at: candidatePreferred, fileManager: fileManager) {
            self.rootURL = candidatePreferred
            self.isUsingFallbackLocation = false
        } else {
            _ = Self.ensureWritableDirectory(at: candidateFallback, fileManager: fileManager)
            self.rootURL = candidateFallback
            self.isUsingFallbackLocation = true
        }
    }

    // MARK: - Bootstrap & Load

    /// Loads the library from disk, creating a default config and starter layouts if none exist yet.
    func loadOrBootstrap(seedStarterLayouts: Bool = true) throws -> CofferLibrarySnapshot {
        try ensureDirectoryStructure()

        if !fileManager.fileExists(atPath: configFileURL.path) {
            let initialLayouts: [SavedLayout] = seedStarterLayouts
                ? Self.bundledStarterLayouts()
                : []
            let initialConfig = CofferConfig(layoutOrder: initialLayouts.map(\.id))
            let snapshot = CofferLibrarySnapshot(
                config: initialConfig,
                layouts: initialLayouts,
                rootURL: rootURL,
                isUsingFallbackLocation: isUsingFallbackLocation
            )
            try persistSnapshot(snapshot)
            return snapshot
        }

        let snapshot = try readAndValidateFromDisk()
        lastKnownGood = snapshot
        lastObservedSignature = try computeDiskSignature()
        try writeBackup(snapshot)
        return snapshot
    }

    /// Sample workspaces bundled with the app (the same files the site offers for download)
    /// that a fresh install starts with.
    static let starterSampleNames = ["research", "inbox"]

    /// Decodes the bundled starter samples. Falls back to the blank starters if any is missing or invalid,
    /// so a fresh install always has something to edit.
    static func bundledStarterLayouts(bundle: Bundle = .main, now: Date = Date()) -> [SavedLayout] {
        let decoded: [SavedLayout] = starterSampleNames.compactMap { name in
            guard let url = bundle.url(forResource: "\(name).coffer", withExtension: "json"),
                  let data = try? Data(contentsOf: url),
                  let document = try? JSONDecoder().decode(PortableLayoutDocument.self, from: data) else {
                return nil
            }
            let layout = document.toSavedLayout(id: UUID().uuidString.lowercased(), now: now)
            return (try? LayoutValidator.validate(layout)) == nil ? nil : layout
        }
        guard decoded.count == starterSampleNames.count else {
            return [.starterTwoColumn(), .starterThreeZone()]
        }
        return decoded
    }

    // MARK: - Reload external edits

    /// Checks whether files on disk changed externally.
    /// - If valid and `isEditorDirty == false`, reloads and updates last-known-good.
    /// - If valid and `isEditorDirty == true`, reports `.deferredBecauseEditorDirty` so UI can prompt.
    /// - If invalid, retains `lastKnownGood` in memory and returns `.rejectedInvalidExternalEdit`.
    func reloadIfChangedOnDisk(isEditorDirty: Bool = false) -> ConfigReloadOutcome {
        guard let currentSig = try? computeDiskSignature() else {
            return .unchanged
        }
        if let previousSig = lastObservedSignature, previousSig == currentSig {
            return .unchanged
        }

        do {
            let snapshot = try readAndValidateFromDisk()
            if isEditorDirty {
                return .deferredBecauseEditorDirty
            }
            lastKnownGood = snapshot
            lastObservedSignature = currentSig
            try? writeBackup(snapshot)
            return .reloaded(snapshot)
        } catch {
            lastObservedSignature = currentSig
            return .rejectedInvalidExternalEdit(message: error.localizedDescription)
        }
    }

    /// Force reload after user confirms discarding dirty editor state, or restore last-known-good to disk.
    func forceReloadFromDisk() throws -> CofferLibrarySnapshot {
        let snapshot = try readAndValidateFromDisk()
        lastKnownGood = snapshot
        lastObservedSignature = try computeDiskSignature()
        try writeBackup(snapshot)
        return snapshot
    }

    func restoreLastKnownGoodToDisk() throws -> CofferLibrarySnapshot? {
        guard let good = lastKnownGood else { return nil }
        try persistSnapshot(good)
        return good
    }

    // MARK: - Mutations

    @discardableResult
    func saveLayout(_ layout: SavedLayout, in current: CofferLibrarySnapshot) throws -> CofferLibrarySnapshot {
        try LayoutValidator.validate(layout)
        try ensureUniqueName(layout.name, excludingID: layout.id, in: current.layouts)

        var layouts = current.layouts
        var config = current.config

        if let index = layouts.firstIndex(where: { $0.id == layout.id }) {
            layouts[index] = layout
        } else {
            layouts.append(layout)
        }
        if !config.layoutOrder.contains(layout.id) {
            config.layoutOrder.append(layout.id)
        }

        let next = CofferLibrarySnapshot(
            config: config,
            layouts: Self.orderLayouts(layouts, by: config.layoutOrder),
            rootURL: rootURL,
            isUsingFallbackLocation: isUsingFallbackLocation
        )
        try persistSnapshot(next)
        return next
    }

    @discardableResult
    func renameLayout(id: String, to newName: String, in current: CofferLibrarySnapshot, now: Date = Date()) throws -> CofferLibrarySnapshot {
        guard let existing = current.layouts.first(where: { $0.id == id }) else {
            throw ConfigStoreError.layoutNotFound(id)
        }
        var updated = existing
        updated.name = newName
        updated.updatedAt = now
        return try saveLayout(updated, in: current)
    }

    @discardableResult
    func duplicateLayout(
        id: String,
        newID: String = UUID().uuidString.lowercased(),
        newName: String? = nil,
        in current: CofferLibrarySnapshot,
        now: Date = Date()
    ) throws -> CofferLibrarySnapshot {
        guard let source = current.layouts.first(where: { $0.id == id }) else {
            throw ConfigStoreError.layoutNotFound(id)
        }
        let proposedName = newName ?? Self.nextCopyName(baseName: source.name, existing: current.layouts)
        var copy = source
        copy.id = newID
        copy.name = proposedName
        copy.shortcut = nil
        copy.createdAt = now
        copy.updatedAt = now
        return try saveLayout(copy, in: current)
    }

    @discardableResult
    func deleteLayout(id: String, in current: CofferLibrarySnapshot) throws -> CofferLibrarySnapshot {
        guard current.layouts.contains(where: { $0.id == id }) else {
            throw ConfigStoreError.layoutNotFound(id)
        }
        let remaining = current.layouts.filter { $0.id != id }
        var config = current.config
        config.layoutOrder.removeAll { $0 == id }

        let next = CofferLibrarySnapshot(
            config: config,
            layouts: Self.orderLayouts(remaining, by: config.layoutOrder),
            rootURL: rootURL,
            isUsingFallbackLocation: isUsingFallbackLocation
        )
        try persistSnapshot(next, removingLayoutIDs: [id])
        return next
    }

    @discardableResult
    func savePreferences(_ preferences: CofferPreferences, shortcuts: CofferGlobalShortcuts? = nil, in current: CofferLibrarySnapshot) throws -> CofferLibrarySnapshot {
        var config = current.config
        config.preferences = preferences
        if let shortcuts {
            config.shortcuts = shortcuts
        }
        try LayoutValidator.validateConfig(config)
        let next = CofferLibrarySnapshot(
            config: config,
            layouts: current.layouts,
            rootURL: rootURL,
            isUsingFallbackLocation: isUsingFallbackLocation
        )
        try persistSnapshot(next)
        return next
    }

    // MARK: - Standalone export / import (schema ready in Phase 1)

    func encodeExportedLayout(
        _ layout: SavedLayout,
        connectedDisplays: [ConnectedDisplay] = [],
        exportedAt: Date = Date()
    ) throws -> Data {
        try LayoutValidator.validate(layout)
        let portable = layout.sanitizedForExport(enrichingRolesFrom: connectedDisplays)
        let doc = PortableLayoutDocument(from: portable)
        return try Self.makeEncoder().encode(doc)
    }

    func importExportedLayout(
        from data: Data,
        overrideName: String? = nil,
        newID: String = UUID().uuidString.lowercased(),
        in current: CofferLibrarySnapshot,
        now: Date = Date()
    ) throws -> CofferLibrarySnapshot {
        let migrated = try CofferSchema.migrateLayoutDataIfNeeded(data)
        let decoder = Self.makeDecoder()

        let importedLayout: SavedLayout
        if let wrapped = try? decoder.decode(ExportedLayoutDocument.self, from: migrated) {
            guard wrapped.schemaVersion == CofferSchema.currentVersion else {
                throw LayoutValidationError.unsupportedSchemaVersion(wrapped.schemaVersion)
            }
            importedLayout = wrapped.layout
        } else if let rawSaved = try? decoder.decode(SavedLayout.self, from: migrated) {
            importedLayout = rawSaved
        } else {
            let portable = try decoder.decode(PortableLayoutDocument.self, from: migrated)
            importedLayout = portable.toSavedLayout(id: newID, now: now)
        }

        var candidate = importedLayout
        candidate.id = newID
        if let overrideName {
            candidate.name = overrideName
        }
        candidate.createdAt = now
        candidate.updatedAt = now

        let trimmedName = candidate.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty {
            candidate.name = trimmedName
        }

        if current.layouts.contains(where: {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(trimmedName) == .orderedSame
        }) {
            throw ConfigStoreError.invalidImportNameCollision(trimmedName.isEmpty ? candidate.name : trimmedName)
        }

        if let shortcut = candidate.shortcut {
            let existingBindings: [(owner: String, chord: String)] = [
                ("Toggle Editor", current.config.shortcuts.toggleEditor.chord),
                ("Undo", current.config.shortcuts.resolvedUndoChord),
                ("Screen Blocking", current.config.shortcuts.resolvedScreenBlockChord),
            ]
            + QuickPlacement.allCases.map { ("Snap \($0.shortLabel)", $0.chord) }
            + current.layouts.compactMap { existing in
                existing.shortcut.map { (existing.name, $0.chord) }
            }

            if ShortcutValidator.validate(
                chord: shortcut.chord,
                ownerName: candidate.name,
                existingBindings: existingBindings,
                ignoreMatchingOwnerName: false
            ) != nil {
                candidate.shortcut = nil
            } else {
                candidate.shortcut = KeyboardShortcutBinding(chord: ShortcutValidator.normalize(shortcut.chord))
            }
        }

        return try saveLayout(candidate, in: current)
    }

    // MARK: - Private persistence helpers

    private func layoutFileURL(for id: String) -> URL {
        layoutsDirectoryURL.appendingPathComponent("\(id).json", isDirectory: false)
    }

    private func ensureDirectoryStructure() throws {
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: layoutsDirectoryURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: backupsDirectoryURL, withIntermediateDirectories: true)
    }

    private func readAndValidateFromDisk() throws -> CofferLibrarySnapshot {
        let rawConfigData = try Data(contentsOf: configFileURL)
        let configData = try CofferSchema.migrateConfigDataIfNeeded(rawConfigData)
        let decoder = Self.makeDecoder()
        let config = try decoder.decode(CofferConfig.self, from: configData)
        try LayoutValidator.validateConfig(config)

        let entries = try fileManager.contentsOfDirectory(
            at: layoutsDirectoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        let jsonFiles = entries
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        var layouts: [SavedLayout] = []
        var seenNames = Set<String>()
        var seenIDs = Set<String>()

        for fileURL in jsonFiles {
            let raw = try Data(contentsOf: fileURL)
            let migrated = try CofferSchema.migrateLayoutDataIfNeeded(raw)
            let layout = try decoder.decode(SavedLayout.self, from: migrated)
            try LayoutValidator.validate(layout)

            guard seenIDs.insert(layout.id).inserted else {
                throw LayoutValidationError.duplicateLayoutID(layout.id)
            }
            let lowerName = layout.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard seenNames.insert(lowerName).inserted else {
                throw ConfigStoreError.duplicateLayoutName(layout.name)
            }
            layouts.append(layout)
        }

        let ordered = Self.orderLayouts(layouts, by: config.layoutOrder)
        return CofferLibrarySnapshot(
            config: config,
            layouts: ordered,
            rootURL: rootURL,
            isUsingFallbackLocation: isUsingFallbackLocation
        )
    }

    private func persistSnapshot(_ snapshot: CofferLibrarySnapshot, removingLayoutIDs: Set<String> = []) throws {
        // A config that exists but never loaded is the user's data: an in-memory fallback must not overwrite it.
        if lastKnownGood == nil, fileManager.fileExists(atPath: configFileURL.path) {
            throw ConfigStoreError.unreadableConfigOnDisk
        }
        try ensureDirectoryStructure()
        try LayoutValidator.validateConfig(snapshot.config)
        var names = Set<String>()
        for layout in snapshot.layouts {
            try LayoutValidator.validate(layout)
            let key = layout.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard names.insert(key).inserted else {
                throw ConfigStoreError.duplicateLayoutName(layout.name)
            }
        }

        let encoder = Self.makeEncoder()

        for layout in snapshot.layouts {
            let data = try encoder.encode(layout)
            try writeAtomically(data, to: layoutFileURL(for: layout.id))
        }

        for removedID in removingLayoutIDs {
            let url = layoutFileURL(for: removedID)
            if fileManager.fileExists(atPath: url.path) {
                try fileManager.removeItem(at: url)
            }
        }

        var normalizedConfig = snapshot.config
        let existingIDs = Set(snapshot.layouts.map(\.id))
        normalizedConfig.layoutOrder = normalizedConfig.layoutOrder.filter { existingIDs.contains($0) }
        for layout in snapshot.layouts where !normalizedConfig.layoutOrder.contains(layout.id) {
            normalizedConfig.layoutOrder.append(layout.id)
        }

        let configData = try encoder.encode(normalizedConfig)
        try writeAtomically(configData, to: configFileURL)

        let finalized = CofferLibrarySnapshot(
            config: normalizedConfig,
            layouts: Self.orderLayouts(snapshot.layouts, by: normalizedConfig.layoutOrder),
            rootURL: rootURL,
            isUsingFallbackLocation: isUsingFallbackLocation
        )
        lastKnownGood = finalized
        lastObservedSignature = try computeDiskSignature()
        try writeBackup(finalized)
    }

    private func writeBackup(_ snapshot: CofferLibrarySnapshot) throws {
        try fileManager.createDirectory(at: backupsDirectoryURL, withIntermediateDirectories: true)
        let encoder = Self.makeEncoder()
        let configBackupURL = backupsDirectoryURL.appendingPathComponent("config.json", isDirectory: false)
        try writeAtomically(try encoder.encode(snapshot.config), to: configBackupURL)

        let layoutsBackupDir = backupsDirectoryURL.appendingPathComponent("layouts", isDirectory: true)
        try fileManager.createDirectory(at: layoutsBackupDir, withIntermediateDirectories: true)

        let existing = (try? fileManager.contentsOfDirectory(at: layoutsBackupDir, includingPropertiesForKeys: nil)) ?? []
        let activeNames = Set(snapshot.layouts.map { "\($0.id).json" })
        for url in existing where !activeNames.contains(url.lastPathComponent) {
            try? fileManager.removeItem(at: url)
        }

        for layout in snapshot.layouts {
            let target = layoutsBackupDir.appendingPathComponent("\(layout.id).json", isDirectory: false)
            try writeAtomically(try encoder.encode(layout), to: target)
        }
    }

    private func writeAtomically(_ data: Data, to destinationURL: URL) throws {
        var output = data
        if output.last != 0x0A {
            output.append(0x0A)
        }
        try output.write(to: destinationURL, options: [.atomic])
    }

    private func ensureUniqueName(_ name: String, excludingID: String, in layouts: [SavedLayout]) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LayoutValidationError.emptyLayoutName
        }
        let conflict = layouts.contains {
            $0.id != excludingID &&
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(trimmed) == .orderedSame
        }
        if conflict {
            throw ConfigStoreError.duplicateLayoutName(trimmed)
        }
    }

    private static func orderLayouts(_ layouts: [SavedLayout], by order: [String]) -> [SavedLayout] {
        let byID = Dictionary(uniqueKeysWithValues: layouts.map { ($0.id, $0) })
        var result: [SavedLayout] = []
        var visited = Set<String>()
        for id in order {
            if let layout = byID[id], visited.insert(id).inserted {
                result.append(layout)
            }
        }
        let remaining = layouts
            .filter { !visited.contains($0.id) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        result.append(contentsOf: remaining)
        return result
    }

    private static func nextCopyName(baseName: String, existing: [SavedLayout]) -> String {
        let existingNames = Set(existing.map { $0.name.lowercased() })
        let firstCandidate = "\(baseName) Copy"
        if !existingNames.contains(firstCandidate.lowercased()) {
            return firstCandidate
        }
        var index = 2
        while existingNames.contains("\(baseName) Copy \(index)".lowercased()) {
            index += 1
        }
        return "\(baseName) Copy \(index)"
    }

    private static func ensureWritableDirectory(at url: URL, fileManager: FileManager) -> Bool {
        do {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
            let probe = url.appendingPathComponent(".coffer-write-probe-\(UUID().uuidString)")
            try Data("ok".utf8).write(to: probe, options: [.atomic])
            try fileManager.removeItem(at: probe)
            return true
        } catch {
            return false
        }
    }

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    // MARK: - Compact disk signature for external-edit detection (16 bytes/file vs retaining full Data buffers)

    private struct FileStamp: Equatable {
        var byteCount: Int
        var fnv1a64: UInt64

        init(data: Data) {
            self.byteCount = data.count
            var hash: UInt64 = 14695981039346656037
            for byte in data {
                hash ^= UInt64(byte)
                hash = hash &* 1099511628211
            }
            self.fnv1a64 = hash
        }
    }

    private struct DiskSignature: Equatable {
        var files: [String: FileStamp]
    }

    private func computeDiskSignature() throws -> DiskSignature {
        var files: [String: FileStamp] = [:]
        if fileManager.fileExists(atPath: configFileURL.path),
           let data = try? Data(contentsOf: configFileURL, options: .mappedIfSafe) {
            files["config.json"] = FileStamp(data: data)
        }
        if let urls = try? fileManager.contentsOfDirectory(
            at: layoutsDirectoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for url in urls where url.pathExtension.lowercased() == "json" {
                if let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
                    files["layouts/\(url.lastPathComponent)"] = FileStamp(data: data)
                }
            }
        }
        return DiskSignature(files: files)
    }
}
