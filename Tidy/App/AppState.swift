import AppKit
import Foundation
import Observation

/// Single source of truth for app shell + `~/.config/tidy/` library state + canvas editor + Accessibility adapter + Screen Blocking.
@MainActor
@Observable
final class AppState {
    enum EditorPresentation: String, CaseIterable, Identifiable {
        case detachableUtilityPanel

        var id: String { rawValue }

        var title: String {
            switch self {
            case .detachableUtilityPanel:
                return "Detachable utility panel"
            }
        }
    }

    let editorPresentation: EditorPresentation = .detachableUtilityPanel

    private let configStore: TidyConfigStore
    let windowManager: WindowManaging
    let screenBlocker: ScreenBlockerController
    private(set) var library: TidyLibrarySnapshot
    let editor: LayoutEditorViewModel

    var isEditorOpen = false
    var isAccessibilityTrusted = false
    var isScreenBlockingActive = false
    var selectedLayoutID: String?
    var selectedQuickActionMessage: String?
    var configDiagnosticMessage: String?

    var activeSetupProfile: SetupProfile {
        get { editor.activeSetupProfile }
        set { setActiveSetupProfile(newValue) }
    }

    var isEditorDirty: Bool { editor.hasUnsavedChanges }
    var layouts: [SavedLayout] { library.layouts }
    var configRootURL: URL { library.rootURL }
    var isUsingFallbackConfigLocation: Bool { library.isUsingFallbackLocation }

    var selectedLayout: SavedLayout? {
        if let selectedLayoutID,
           let match = library.layouts.first(where: { $0.id == selectedLayoutID }) {
            return match
        }
        return library.layouts.first
    }

    init(
        configStore: TidyConfigStore = TidyConfigStore(),
        windowManager: WindowManaging? = nil,
        screenBlocker: ScreenBlockerController? = nil
    ) {
        self.configStore = configStore
        let resolvedWindowManager = windowManager ?? AccessibilityWindowAdapter()
        self.windowManager = resolvedWindowManager
        self.screenBlocker = screenBlocker ?? ScreenBlockerController()
        self.isAccessibilityTrusted = resolvedWindowManager.isAccessibilityTrusted()

        do {
            let loaded = try configStore.loadOrBootstrap()
            self.library = loaded
            let first = loaded.layouts.first ?? .starterThreeZone()
            self.selectedLayoutID = first.id
            let liveDisplays = resolvedWindowManager.connectedDisplays().map(\.reference)
            let editorVM = LayoutEditorViewModel(
                initialLayout: first,
                displays: liveDisplays.isEmpty ? LayoutEditorViewModel.defaultDisplays : liveDisplays
            )
            editorVM.activeSetupProfile = loaded.config.preferences.activeSetupProfile
            editorVM.updateAvailableDisplays(liveDisplays)
            self.editor = editorVM
        } catch {
            let fallbackLayout = SavedLayout.starterThreeZone()
            let empty = TidyLibrarySnapshot(
                config: TidyConfig(),
                layouts: [fallbackLayout],
                rootURL: configStore.rootURL,
                isUsingFallbackLocation: configStore.isUsingFallbackLocation
            )
            self.library = empty
            self.selectedLayoutID = fallbackLayout.id
            self.editor = LayoutEditorViewModel(initialLayout: fallbackLayout)
            self.configDiagnosticMessage = "Config load error: \(error.localizedDescription)"
        }
    }

    func openEditor() {
        isEditorOpen = true
        refreshEnvironmentState()
    }

    func closeEditor() {
        isEditorOpen = false
    }

    func toggleEditor() {
        isEditorOpen.toggle()
    }

    // MARK: - Accessibility permission flow

    func refreshPermissionStatus() {
        isAccessibilityTrusted = windowManager.isAccessibilityTrusted()
    }

    func promptForAccessibilityPermission() {
        windowManager.requestAccessibilityPermissionPrompt()
        refreshPermissionStatus()
    }

    func openAccessibilitySettings() {
        windowManager.openAccessibilitySettings()
    }

    func refreshEnvironmentState() {
        refreshPermissionStatus()
        let connected = windowManager.connectedDisplays().map(\.reference)
        editor.updateAvailableDisplays(connected)
        refreshFromConfigOnDisk()
    }

    // MARK: - Setup profile (Regular vs Work)

    func setActiveSetupProfile(_ profile: SetupProfile) {
        editor.activeSetupProfile = profile
        var prefs = library.config.preferences
        prefs.activeSetupProfile = profile
        if let updated = try? configStore.savePreferences(prefs, in: library) {
            library = updated
        }
    }

    // MARK: - Quick placements (Phase 3 real window moves)

    @discardableResult
    func performQuickPlacement(_ placement: QuickPlacement) -> WindowMoveOutcome {
        refreshPermissionStatus()
        guard isAccessibilityTrusted else {
            let outcome = WindowMoveOutcome.permissionMissing
            selectedQuickActionMessage = outcome.summaryText
            editor.errorBanner = outcome.summaryText
            return outcome
        }

        guard let focused = windowManager.focusedEligibleWindow() else {
            let outcome = WindowMoveOutcome.noEligibleFocusedWindow
            selectedQuickActionMessage = outcome.summaryText
            editor.errorBanner = outcome.summaryText
            return outcome
        }

        let displays = windowManager.connectedDisplays()
        guard let targetDisplay = DisplayGeometry.display(containing: focused.frame, in: displays) else {
            let outcome = WindowMoveOutcome.displayUnavailable(.builtInPreview)
            selectedQuickActionMessage = outcome.summaryText
            return outcome
        }

        let normalized = DisplayGeometry.normalizedRect(for: placement)
        let targetRect = DisplayGeometry.screenRect(for: normalized, in: targetDisplay.usableFrame)
        let outcome = windowManager.setWindowFrame(focused, to: targetRect)
        selectedQuickActionMessage = outcome.summaryText
        if outcome.isSuccess {
            editor.statusBanner = outcome.summaryText
            editor.errorBanner = nil
        } else {
            editor.errorBanner = outcome.summaryText
        }
        return outcome
    }

    // MARK: - Capture from screen

    func captureCurrentScreenIntoDraft() {
        refreshPermissionStatus()
        guard isAccessibilityTrusted else {
            editor.errorBanner = "Grant Accessibility access first so Tidy can inspect window frames on your screen."
            return
        }

        let displays = windowManager.connectedDisplays()
        let targetDisplay = DisplayGeometry.resolveDisplay(
            for: editor.draft,
            profile: activeSetupProfile,
            connected: displays
        ) ?? displays.first

        guard let display = targetDisplay else {
            editor.errorBanner = "No connected display found to capture."
            return
        }

        let windows = windowManager.enumerateEligibleWindows()
        let proposedName = nextCapturedLayoutName()
        guard var captured = ScreenArrangementCapture.captureDraft(
            from: windows,
            on: display,
            profile: activeSetupProfile,
            layoutName: proposedName
        ) else {
            editor.errorBanner = "No eligible open windows found on \(display.reference.localizedName). Open a few apps and try Capture again."
            return
        }

        // Keep updating the currently selected layout ID if the user prefers, or create a new layout ID if name is new.
        captured.id = UUID().uuidString.lowercased()
        editor.loadCapturedDraft(captured)
    }

    // MARK: - Screen Blocking

    func toggleScreenBlocking() {
        if isScreenBlockingActive {
            deactivateScreenBlocking()
        } else {
            activateScreenBlocking()
        }
    }

    func activateScreenBlocking() {
        let displays = windowManager.connectedDisplays()
        let regions = ScreenBlockPlanner.plannedRegions(
            for: editor.draft,
            profile: activeSetupProfile,
            connectedDisplays: displays
        )
        guard !regions.isEmpty else {
            editor.errorBanner = "Mark at least one zone as Blocked (or enable 'Block other screens' with a second display) to use Screen Blocking."
            return
        }
        screenBlocker.activate(regions: regions) { [weak self] in
            self?.deactivateScreenBlocking()
        }
        isScreenBlockingActive = screenBlocker.isBlockingActive
        let summary = "Screen Blocking active on \(regions.count) region(s) — click Unblock or press Esc."
        editor.statusBanner = summary
        selectedQuickActionMessage = summary
    }

    func deactivateScreenBlocking() {
        screenBlocker.deactivate()
        isScreenBlockingActive = false
        let summary = "Screen Blocking turned off."
        editor.statusBanner = summary
        selectedQuickActionMessage = summary
    }

    // MARK: - Layout selection & library persistence

    func selectLayout(id: String, forceDiscardUnsaved: Bool = false) {
        guard id != selectedLayoutID else { return }
        if editor.hasUnsavedChanges && !forceDiscardUnsaved {
            editor.pendingLayoutSwitchID = id
            return
        }
        selectedLayoutID = id
        if let match = library.layouts.first(where: { $0.id == id }) {
            editor.loadLayout(match)
        }
    }

    func confirmPendingLayoutSwitchDiscardingChanges() {
        guard let targetID = editor.pendingLayoutSwitchID else { return }
        editor.pendingLayoutSwitchID = nil
        selectLayout(id: targetID, forceDiscardUnsaved: true)
    }

    func saveAndCompletePendingLayoutSwitch() {
        guard let targetID = editor.pendingLayoutSwitchID else { return }
        if saveCurrentDraft() {
            editor.pendingLayoutSwitchID = nil
            selectLayout(id: targetID, forceDiscardUnsaved: true)
        }
    }

    func noteQuickAction(_ message: String) {
        selectedQuickActionMessage = message
    }

    func createNewStarterLayout(name: String? = nil) {
        do {
            let proposed = name ?? nextStarterLayoutName()
            let defaultDisplay = windowManager.connectedDisplays().first?.reference ?? .builtInPreview
            let layout = SavedLayout.starterThreeZone(name: proposed, display: defaultDisplay)
            library = try configStore.saveLayout(layout, in: library)
            selectedLayoutID = layout.id
            editor.loadLayout(layout)
            editor.statusBanner = "Created '\(layout.name)'"
            configDiagnosticMessage = nil
        } catch {
            editor.errorBanner = error.localizedDescription
            configDiagnosticMessage = error.localizedDescription
        }
    }

    func duplicateSelectedLayout() {
        guard let id = selectedLayout?.id else { return }
        do {
            let beforeIDs = Set(library.layouts.map(\.id))
            library = try configStore.duplicateLayout(id: id, in: library)
            if let added = library.layouts.first(where: { !beforeIDs.contains($0.id) }) {
                selectedLayoutID = added.id
                editor.loadLayout(added)
                editor.statusBanner = "Duplicated as '\(added.name)'"
            }
            configDiagnosticMessage = nil
        } catch {
            editor.errorBanner = error.localizedDescription
            configDiagnosticMessage = error.localizedDescription
        }
    }

    func deleteSelectedLayout() {
        guard let id = selectedLayout?.id else { return }
        do {
            let deletedName = selectedLayout?.name ?? "layout"
            library = try configStore.deleteLayout(id: id, in: library)
            if library.layouts.isEmpty {
                let replacement = SavedLayout.starterTwoColumn(name: "Workspace")
                library = try configStore.saveLayout(replacement, in: library)
            }
            if let next = library.layouts.first {
                selectedLayoutID = next.id
                editor.loadLayout(next)
                editor.statusBanner = "Deleted '\(deletedName)'"
            }
            configDiagnosticMessage = nil
        } catch {
            editor.errorBanner = error.localizedDescription
            configDiagnosticMessage = error.localizedDescription
        }
    }

    @discardableResult
    func saveCurrentDraft() -> Bool {
        do {
            var toSave = editor.draft
            toSave.updatedAt = Date()
            library = try configStore.saveLayout(toSave, in: library)
            selectedLayoutID = toSave.id
            editor.markSaved(toSave)
            configDiagnosticMessage = nil
            return true
        } catch {
            editor.errorBanner = error.localizedDescription
            return false
        }
    }

    func saveLayout(_ layout: SavedLayout) throws {
        library = try configStore.saveLayout(layout, in: library)
        selectedLayoutID = layout.id
        editor.markSaved(layout)
        configDiagnosticMessage = nil
    }

    /// Invoked on app activation / user demand to pick up external dotfiles edits safely.
    func refreshFromConfigOnDisk() {
        switch configStore.reloadIfChangedOnDisk(isEditorDirty: isEditorDirty) {
        case .unchanged:
            break
        case .reloaded(let next):
            library = next
            editor.activeSetupProfile = next.config.preferences.activeSetupProfile
            if let selectedLayoutID,
               let updated = next.layouts.first(where: { $0.id == selectedLayoutID }) {
                editor.loadLayout(updated)
            } else if let first = next.layouts.first {
                self.selectedLayoutID = first.id
                editor.loadLayout(first)
            }
            configDiagnosticMessage = nil
        case .deferredBecauseEditorDirty:
            configDiagnosticMessage = "External config change detected. Save or Revert edits to reload from disk."
        case .rejectedInvalidExternalEdit(let message):
            configDiagnosticMessage = "Kept last-known-good config; disk edit invalid: \(message)"
        }
    }

    private func nextStarterLayoutName() -> String {
        let base = "Workspace"
        let existing = Set(library.layouts.map { $0.name.lowercased() })
        if !existing.contains(base.lowercased()) {
            return base
        }
        var n = 2
        while existing.contains("\(base) \(n)".lowercased()) {
            n += 1
        }
        return "\(base) \(n)"
    }

    private func nextCapturedLayoutName() -> String {
        let base = "Captured \(activeSetupProfile.shortTitle)"
        let existing = Set(library.layouts.map { $0.name.lowercased() })
        if !existing.contains(base.lowercased()) {
            return base
        }
        var n = 2
        while existing.contains("\(base) \(n)".lowercased()) {
            n += 1
        }
        return "\(base) \(n)"
    }
}
