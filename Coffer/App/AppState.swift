import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

struct AllDisplaysAssignment: Equatable, Identifiable, Sendable {
    var display: ConnectedDisplay
    var layout: SavedLayout
    var isPinnedDefault: Bool
    var isSecondarySlice: Bool = false

    var id: String { display.id }
}

struct AllDisplaysPlan: Equatable, Sendable {
    var connectedDisplays: [ConnectedDisplay]
    var assignments: [AllDisplaysAssignment]
    var chosenLayouts: [SavedLayout]
    var activeModeName: String? = nil

    var coveredDisplayCount: Int { assignments.count }

    var uncoveredDisplays: [ConnectedDisplay] {
        let coveredIDs = Set(assignments.map(\.display.id))
        return connectedDisplays.filter { !coveredIDs.contains($0.id) }
    }

    var isReadyForMultiDisplay: Bool {
        connectedDisplays.count > 1 && coveredDisplayCount >= 2
    }

    var singleLineMappingSummary: String {
        assignments
            .map { "\($0.display.reference.localizedName) → \($0.layout.name)" }
            .joined(separator: "  ·  ")
    }

    var helpTooltip: String {
        guard isReadyForMultiDisplay else {
            if let activeModeName {
                return "Save workspaces in '\(activeModeName)' with assigned apps on at least 2 connected displays to arrange all displays at once."
            }
            return "Save workspaces with assigned apps on at least 2 connected displays to arrange all displays at once."
        }
        let lines = assignments.map { item in
            let pinSuffix = item.isPinnedDefault ? " ★" : ""
            return "• \(item.display.reference.localizedName) → \(item.layout.name)\(pinSuffix)"
        }
        let scopeSuffix = activeModeName.map { " for '\($0)'" } ?? ""
        var summary = "Arrange \(coveredDisplayCount) of \(connectedDisplays.count) displays\(scopeSuffix) (1-click Undo):\n" + lines.joined(separator: "\n")
        let uncovered = uncoveredDisplays
        if !uncovered.isEmpty {
            let names = uncovered.map(\.reference.localizedName).joined(separator: ", ")
            summary += "\nNo workspace with apps yet for: \(names)."
        }
        return summary
    }
}

/// Single source of truth for app shell, `~/.config/coffer/` library, canvas editor,
/// Accessibility window adapter, Screen Blocking, apply preflight, single-step Undo, and guided setup.
@MainActor
@Observable
final class AppState {
    private let configStore: CofferConfigStore
    let windowManager: WindowManaging
    let screenBlocker: ScreenBlockerController
    let screenOverlayPreview: ScreenOverlayPreviewController
    private let hotkeyCenter = GlobalHotkeyCenter()
    private var lastRegisteredHotkeyItems: [GlobalHotkeyPlan.Item] = []
    private let resultToast = ResultToastController()
    private(set) var library: CofferLibrarySnapshot {
        didSet { syncGlobalHotkeys() }
    }
    let editor: LayoutEditorViewModel
    private var screenChangeObserver: NSObjectProtocol?

    var connectedDisplaysList: [ConnectedDisplay] = []
    var isEditorOpen = false
    /// True while apply waits for freshly launched apps to open a window. Blocks a second apply from re-entering.
    private(set) var isLaunchingApps = false
    /// How long apply waits for a cold-launched app to show a window before placing the rest.
    var launchWaitTimeout: TimeInterval = 10
    var isAccessibilityTrusted = false
    var isScreenBlockingActive = false
    var isScreenPreviewPinned = false
    var isShowingQuickPickerSheet = false
    var isShowingGuidedSetupSheet = false
    var isShowingEditorWalkthrough = false
    private var didRevealMenuBarOnboarding = false
    var activeSystemFocusWorkspaceID: String? = nil
    var activeFocusFilterSummary: String? = nil
    var activePreflightPlan: LayoutApplyPreflightPlan?
    var lastUndoTransaction: LayoutUndoTransaction?

    var selectedLayoutID: String?
    var selectedQuickActionMessage: String?
    var configDiagnosticMessage: String?
    var availableUpdate: AvailableReleaseUpdate? = nil
    var updatePhase: AppUpdatePhase = .idle
    private(set) var isCheckingForUpdates = false

    var activeSetupProfile: SetupProfile {
        get { editor.activeSetupProfile }
        set { setActiveSetupProfile(newValue) }
    }

    var canUndoLastApply: Bool {
        lastUndoTransaction != nil
    }

    var isEditorDirty: Bool { editor.hasUnsavedChanges }
    var layouts: [SavedLayout] { library.layouts }
    var workspaceModes: [WorkspaceMode] { library.config.preferences.workspaceModes }
    var activeWorkspaceModeID: String? {
        guard let candidate = library.config.preferences.activeWorkspaceModeID,
              workspaceModes.contains(where: { $0.id == candidate }) else {
            return nil
        }
        return candidate
    }
    var activeWorkspaceMode: WorkspaceMode? {
        guard let id = activeWorkspaceModeID else { return nil }
        return workspaceModes.first(where: { $0.id == id })
    }
    var visibleLayouts: [SavedLayout] {
        guard let activeWorkspaceModeID else { return library.layouts }
        return library.layouts.filter { $0.modeID == activeWorkspaceModeID }
    }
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
        configStore: CofferConfigStore = CofferConfigStore(),
        windowManager: WindowManaging? = nil,
        screenBlocker: ScreenBlockerController? = nil,
        screenOverlayPreview: ScreenOverlayPreviewController? = nil
    ) {
        self.configStore = configStore
        let resolvedWindowManager = windowManager ?? AccessibilityWindowAdapter()
        self.windowManager = resolvedWindowManager
        self.screenBlocker = screenBlocker ?? ScreenBlockerController()
        self.screenOverlayPreview = screenOverlayPreview ?? ScreenOverlayPreviewController()
        self.isAccessibilityTrusted = resolvedWindowManager.isAccessibilityTrusted()

        let sortedConnected = Self.sortDisplaysLeftToRight(resolvedWindowManager.connectedDisplays())
        self.connectedDisplaysList = sortedConnected
        let liveDisplays = sortedConnected.map(\.reference)

        do {
            let loaded = try configStore.loadOrBootstrap()
            self.library = loaded
            let first = loaded.layouts.first ?? .starterThreeZone()
            self.selectedLayoutID = first.id
            let editorVM = LayoutEditorViewModel(
                initialLayout: first,
                displays: liveDisplays.isEmpty ? LayoutEditorViewModel.defaultDisplays : liveDisplays
            )
            editorVM.activeSetupProfile = loaded.config.preferences.activeSetupProfile
            editorVM.updateConnectedDisplays(sortedConnected)
            self.editor = editorVM
        } catch {
            let fallbackLayout = SavedLayout.starterThreeZone()
            let empty = CofferLibrarySnapshot(
                config: CofferConfig(),
                layouts: [fallbackLayout],
                rootURL: configStore.rootURL,
                isUsingFallbackLocation: configStore.isUsingFallbackLocation
            )
            self.library = empty
            self.selectedLayoutID = fallbackLayout.id
            let editorVM = LayoutEditorViewModel(initialLayout: fallbackLayout)
            editorVM.updateConnectedDisplays(sortedConnected)
            self.editor = editorVM
            self.configDiagnosticMessage = "Config load error: \(error.localizedDescription)"
            CofferLog.config.error("Config load failed; using an unsaved fallback layout: \(error.localizedDescription, privacy: .public)")
        }

        self.screenChangeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleDisplaysChanged()
            }
        }
        syncGlobalHotkeys()
    }

    private static func sortDisplaysLeftToRight(_ displays: [ConnectedDisplay]) -> [ConnectedDisplay] {
        displays.sorted { a, b in
            if abs(a.fullFrame.minX - b.fullFrame.minX) > 10 {
                return a.fullFrame.minX < b.fullFrame.minX
            }
            return a.fullFrame.minY < b.fullFrame.minY
        }
    }

    /// Shows the editor in its own panel under the menu bar icon.
    func openEditor() {
        isEditorOpen = true
        refreshEnvironmentState()
        guard !isRunningUnderXCTest else { return }
        EditorPanelController.shared.show(appState: self)
    }

    func closeEditor() {
        isEditorOpen = false
        guard !isRunningUnderXCTest else { return }
        EditorPanelController.shared.hide()
    }

    func toggleEditor() {
        if EditorPanelController.shared.isShowing {
            closeEditor()
        } else {
            openEditor()
        }
    }

    private func performGlobalHotkey(_ kind: GlobalHotkeyPlan.Kind) {
        switch kind {
        case .toggleEditor:
            toggleEditor()
        case .undo:
            _ = undoLastLayoutApplication()
        case .toggleScreenBlocking:
            toggleScreenBlocking()
        case .snap(let placement):
            _ = performQuickPlacement(placement)
        case .applyLayout(let id):
            guard let layout = library.layouts.first(where: { $0.id == id }) else { return }
            selectLayout(id: id, forceDiscardUnsaved: true)
            _ = applyLayoutImmediately(layout)
        }
    }

    private func syncGlobalHotkeys() {
        guard !isRunningUnderXCTest else { return }
        let planned = GlobalHotkeyPlan.items(for: library)
        guard planned != lastRegisteredHotkeyItems else { return }
        lastRegisteredHotkeyItems = planned
        let failures = hotkeyCenter.register(planned) { [weak self] kind in
            self?.performGlobalHotkey(kind)
        }
        let prefix = "Could not register global shortcut"
        if failures.isEmpty {
            if configDiagnosticMessage?.hasPrefix(prefix) == true {
                configDiagnosticMessage = nil
            }
        } else if configDiagnosticMessage == nil || configDiagnosticMessage?.hasPrefix(prefix) == true {
            configDiagnosticMessage = "\(prefix): \(failures.joined(separator: ", "))."
        }
    }

    // MARK: - Accessibility permission flow

    private var permissionWatchTimer: Timer?

    func refreshPermissionStatus() {
        let trusted = windowManager.isAccessibilityTrusted()
        if trusted != isAccessibilityTrusted {
            CofferLog.permissions.info("Accessibility trust changed to \(trusted, privacy: .public)")
        }
        isAccessibilityTrusted = trusted
        if trusted {
            permissionWatchTimer?.invalidate()
            permissionWatchTimer = nil
            if editor.errorBanner == WindowMoveOutcome.permissionMissing.summaryText {
                editor.errorBanner = nil
            }
            if selectedQuickActionMessage == WindowMoveOutcome.permissionMissing.summaryText {
                selectedQuickActionMessage = "Accessibility access granted — ready to place and capture windows."
            }
        } else {
            startPermissionWatchIfNeeded()
        }
    }

    private func startPermissionWatchIfNeeded() {
        guard permissionWatchTimer == nil else { return }
        permissionWatchTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.windowManager.isAccessibilityTrusted() {
                    self.refreshPermissionStatus()
                    self.editor.refreshRunningAppsIntoTray()
                }
            }
        }
    }

    func promptForAccessibilityPermission() {
        windowManager.requestAccessibilityPermissionPrompt()
        refreshPermissionStatus()
    }

    /// Resets any stale TCC entry from an earlier ad-hoc build and re-prompts for the current binary.
    func resetAndPromptForAccessibilityPermission() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", "Accessibility", Bundle.main.bundleIdentifier ?? "app.coffer.macos"]
        do {
            try process.run()
            process.waitUntilExit()
            CofferLog.permissions.info("tccutil reset finished with status \(process.terminationStatus, privacy: .public)")
        } catch {
            CofferLog.permissions.error("tccutil reset failed: \(error.localizedDescription, privacy: .public)")
        }
        windowManager.requestAccessibilityPermissionPrompt()
        refreshPermissionStatus()
    }

    func openAccessibilitySettings() {
        windowManager.openAccessibilitySettings()
    }

    func refreshEnvironmentState() {
        refreshPermissionStatus()
        syncConnectedDisplays()
        refreshFromConfigOnDisk()
        if !isRunningUnderXCTest {
            Task { @MainActor [weak self] in
                await self?.checkForUpdatesIfDue()
            }
        }
    }

    // MARK: - Lightweight Release Updates

    func checkForUpdatesIfDue() async {
        guard !isRunningUnderXCTest else { return }
        let timestamp = UserDefaults.standard.object(forKey: ReleaseUpdateChecker.lastCheckDefaultsKey) as? TimeInterval
        let lastDate = timestamp.map { Date(timeIntervalSince1970: $0) }
        guard ReleaseUpdateChecker.shouldPerformAutomaticCheck(lastCheck: lastDate) else { return }
        await checkForUpdates(userInitiated: false)
    }

    func checkForUpdates(userInitiated: Bool) async {
        guard !isCheckingForUpdates else { return }
        isCheckingForUpdates = true
        defer { isCheckingForUpdates = false }

        do {
            let update = try await ReleaseUpdateChecker.fetchLatestRelease()
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: ReleaseUpdateChecker.lastCheckDefaultsKey)
            if let update {
                if !userInitiated,
                   UserDefaults.standard.string(forKey: ReleaseUpdateChecker.dismissedVersionDefaultsKey) == update.version {
                    return
                }
                availableUpdate = update
                if userInitiated {
                    let message = "Update \(update.displayTag) is available."
                    selectedQuickActionMessage = message
                    editor.statusBanner = message
                }
            } else {
                availableUpdate = nil
                if userInitiated {
                    let message = "Coffer v\(ReleaseUpdateChecker.currentAppVersion()) is up to date."
                    selectedQuickActionMessage = message
                    editor.statusBanner = message
                }
            }
        } catch {
            CofferLog.updates.error("Update check failed: \(error.localizedDescription, privacy: .public)")
            if userInitiated {
                let message = "Could not check for updates right now."
                selectedQuickActionMessage = message
                editor.statusBanner = message
            }
        }
    }

    /// Why the update cannot be installed from inside the app, or nil when it can.
    var updateInstallBlocker: String? {
        guard let update = availableUpdate else { return "No update is available." }
        if update.downloadURL == nil { return "This release has no disk image to install." }
        return AppUpdateInstaller.installBlocker()
    }

    /// Downloads, checks and installs the available update, then reopens Coffer.
    func installAvailableUpdate() async {
        guard let update = availableUpdate, !updatePhase.isBusy else { return }
        if updateInstallBlocker != nil {
            openAvailableUpdateReleasePage()
            return
        }
        updatePhase = .downloading
        do {
            let prepared = try await AppUpdateInstaller.prepare(update: update) { [weak self] phase in
                self?.updatePhase = phase
            }
            updatePhase = .installing
            try AppUpdateInstaller.launchSwap(for: prepared)
            CofferLog.updates.info("Installing \(update.displayTag, privacy: .public) and relaunching")
            NSApp.terminate(nil)
        } catch {
            CofferLog.updates.error("Update install failed: \(error.localizedDescription, privacy: .public)")
            updatePhase = .failed(error.localizedDescription)
        }
    }

    func consumePendingUpdateSwapErrorIfAny() {
        guard !isRunningUnderXCTest else { return }
        guard let message = AppUpdateInstaller.consumeLastSwapError() else { return }
        CofferLog.updates.error("Previous update swap failed: \(message, privacy: .public)")
        let summary = "Update failed: \(message)"
        selectedQuickActionMessage = summary
        editor.errorBanner = summary
    }

    func openAvailableUpdateReleasePage() {
        let url = availableUpdate?.releaseURL ?? ProductIdentity.releasesPageURL
        NSWorkspace.shared.open(url)
    }

    func dismissAvailableUpdate() {
        guard !updatePhase.isBusy else { return }
        updatePhase = .idle
        if let update = availableUpdate {
            UserDefaults.standard.set(update.version, forKey: ReleaseUpdateChecker.dismissedVersionDefaultsKey)
        }
        availableUpdate = nil
    }

    func syncConnectedDisplays() {
        let sorted = Self.sortDisplaysLeftToRight(windowManager.connectedDisplays())
        connectedDisplaysList = sorted
        editor.updateConnectedDisplays(sorted)
        refreshPinnedScreenPreviewIfNeeded()
    }

    private func handleDisplaysChanged() {
        syncConnectedDisplays()
        let names = connectedDisplaysList.map(\.reference.localizedName).joined(separator: ", ")
        editor.statusBanner = "Displays updated (\(connectedDisplaysList.count) connected: \(names))"
    }

    // MARK: - Live On-Screen Zone Preview (Physical External Monitor Preview)

    func selectTargetDisplayForActiveProfile(_ display: DisplayReference, flashOnScreen: Bool = true) {
        editor.updateTargetDisplayForActiveProfile(display)
        if isScreenPreviewPinned {
            refreshPinnedScreenPreviewIfNeeded()
        } else if flashOnScreen {
            flashZonePreviewOnPhysicalScreen(for: display)
        }
    }

    private var isRunningUnderXCTest: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    func flashZonePreviewOnPhysicalScreen(for displayRef: DisplayReference? = nil) {
        guard !isRunningUnderXCTest else { return }
        let targetRef = displayRef ?? editor.currentSetupDisplay
        guard let connected = DisplayGeometry.matchDisplay(targetRef, in: connectedDisplaysList)
                ?? DisplayGeometry.mainDisplay(in: connectedDisplaysList)
                ?? connectedDisplaysList.first else {
            return
        }
        screenOverlayPreview.showPreview(
            for: editor.draft,
            on: connected,
            profile: activeSetupProfile,
            durationSeconds: 2.2
        )
    }

    func togglePinnedScreenPreview() {
        if isScreenPreviewPinned {
            isScreenPreviewPinned = false
            screenOverlayPreview.hidePreview()
            editor.statusBanner = "Live on-screen zone preview hidden."
        } else {
            isScreenPreviewPinned = true
            refreshPinnedScreenPreviewIfNeeded()
            editor.statusBanner = "Showing live zones on \(editor.currentSetupDisplay.localizedName)."
        }
    }

    func refreshPinnedScreenPreviewIfNeeded() {
        guard isScreenPreviewPinned, !isRunningUnderXCTest else { return }
        let targetRef = editor.currentSetupDisplay
        guard let connected = DisplayGeometry.matchDisplay(targetRef, in: connectedDisplaysList)
                ?? DisplayGeometry.mainDisplay(in: connectedDisplaysList)
                ?? connectedDisplaysList.first else {
            screenOverlayPreview.hidePreview()
            return
        }
        screenOverlayPreview.showPreview(
            for: editor.draft,
            on: connected,
            profile: activeSetupProfile,
            durationSeconds: nil
        ) { [weak self] in
            self?.isScreenPreviewPinned = false
        }
    }

    // MARK: - Setup profile (Regular vs Work)

    func setActiveSetupProfile(_ profile: SetupProfile) {
        editor.activeSetupProfile = profile
        var prefs = library.config.preferences
        prefs.activeSetupProfile = profile
        persistPreferences(prefs)
        if isScreenPreviewPinned {
            refreshPinnedScreenPreviewIfNeeded()
        } else {
            flashZonePreviewOnPhysicalScreen()
        }
    }

    // MARK: - macOS Focus Filter & Time-of-Day Sync (Evaluated On Demand, Zero Polling)

    /// Returns the best matching workspace for the active macOS Focus Filter or the current local hour (`0...23`).
    func recommendedLayout(
        forHour hour: Int = Calendar.current.component(.hour, from: Date())
    ) -> SavedLayout? {
        if let focusWorkspaceID = activeSystemFocusWorkspaceID,
           let activeFilterMatch = library.layouts.first(where: { $0.id == focusWorkspaceID }) {
            return activeFilterMatch
        }
        return library.layouts.first(where: { $0.focusSchedule?.matchesHour(hour) == true })
    }

    /// Invoked by `CofferFocusFilterIntent` when macOS turns a Focus Mode on or off, or by Shortcuts.
    @discardableResult
    func applySystemFocusFilter(
        workspaceID: String?,
        setupProfile: SetupProfile?,
        shieldOtherDisplays: Bool,
        launchMissingApps: Bool
    ) -> LayoutApplyExecutionReport? {
        refreshFromConfigOnDisk()

        guard let workspaceID else {
            activeSystemFocusWorkspaceID = nil
            activeFocusFilterSummary = nil
            if isScreenBlockingActive {
                deactivateScreenBlocking()
            }
            selectedQuickActionMessage = "macOS Focus ended."
            return nil
        }

        guard let matched = library.layouts.first(where: { $0.id == workspaceID }) else {
            activeSystemFocusWorkspaceID = nil
            activeFocusFilterSummary = nil
            selectedQuickActionMessage = "macOS Focus active (selected Coffer workspace not found)."
            CofferLog.apply.error("Focus filter workspace \(workspaceID, privacy: .public) not found among \(self.library.layouts.count, privacy: .public) layouts")
            return nil
        }

        activeSystemFocusWorkspaceID = matched.id
        activeFocusFilterSummary = matched.name

        if let targetProfile = setupProfile ?? matched.focusSchedule?.preferredSetupProfile {
            setActiveSetupProfile(targetProfile)
        }
        selectLayout(id: matched.id, forceDiscardUnsaved: true)

        let report = applyLayoutImmediately(matched, launchMissingApps: launchMissingApps)
        if shieldOtherDisplays || matched.effectiveScreenBlocking.blockOtherDisplays {
            _ = activateScreenBlocking()
        }
        return report
    }

    /// Reads the currently active macOS Focus Filter on launch so Coffer reflects an already-active Focus Mode.
    func syncCurrentSystemFocusFilterOnLaunch() async {
        guard !isRunningUnderXCTest else { return }
        guard let current = try? await CofferFocusFilterIntent.current else { return }

        if let id = current.workspace?.id,
           let matched = library.layouts.first(where: { $0.id == id }) {
            activeSystemFocusWorkspaceID = matched.id
            activeFocusFilterSummary = matched.name
        }
    }

    func openSystemFocusSettings() {
        if let focusURL = URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension"),
           NSWorkspace.shared.open(focusURL) {
            return
        }
        if let fallbackURL = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
            NSWorkspace.shared.open(fallbackURL)
        }
    }

    // MARK: - Guided first-run setup (Phase 6)

    func openGuidedSetup() {
        isShowingGuidedSetupSheet = true
    }

    /// Opens the menu-bar walkthrough once, before the real controls are available.
    func revealMenuBarOnboardingIfNeeded() {
        guard !library.config.preferences.hasCompletedGuidedOnboarding else { return }
        guard !didRevealMenuBarOnboarding else { return }
        didRevealMenuBarOnboarding = true
        MenuBarExtraOpener.pop()
    }

    func completeGuidedOnboarding() {
        var prefs = library.config.preferences
        prefs.hasCompletedGuidedOnboarding = true
        persistPreferences(prefs)
    }

    /// Finishes first-run after Guided Setup so the menu bar and editor both leave tutorial mode.
    func completeFirstRunOnboarding(markEditorWalkthroughComplete: Bool = true) {
        var prefs = library.config.preferences
        prefs.hasCompletedGuidedOnboarding = true
        if markEditorWalkthroughComplete {
            prefs.hasCompletedEditorWalkthrough = true
            isShowingEditorWalkthrough = false
        }
        persistPreferences(prefs)
    }

    /// On a fresh install, opens the editor panel with the walkthrough first before anything else.
    func presentFirstLaunchWalkthroughIfNeeded() {
        guard !isRunningUnderXCTest else { return }
        guard !library.config.preferences.hasCompletedEditorWalkthrough else { return }
        isShowingEditorWalkthrough = true
        openEditor()
    }

    func openEditorWalkthrough() {
        isShowingEditorWalkthrough = true
    }

    func completeEditorWalkthrough(skipped: Bool = false) {
        isShowingEditorWalkthrough = false
        var prefs = library.config.preferences
        let needsGuidedSetup = !prefs.hasCompletedGuidedOnboarding
        var changed = false
        if !prefs.hasCompletedEditorWalkthrough {
            prefs.hasCompletedEditorWalkthrough = true
            changed = true
        }
        if skipped && !prefs.hasCompletedGuidedOnboarding {
            prefs.hasCompletedGuidedOnboarding = true
            changed = true
        }
        if changed, !persistPreferences(prefs) {
            library.config.preferences = prefs
        }
        if !skipped && needsGuidedSetup {
            isShowingGuidedSetupSheet = true
        }
    }

    /// Starts the first-run flow: editor walkthrough first on a fresh install, then Guided Setup.
    func beginFirstRunSetup() {
        if !library.config.preferences.hasCompletedEditorWalkthrough {
            isShowingEditorWalkthrough = true
            openEditor()
        } else {
            openEditor()
            isShowingGuidedSetupSheet = true
        }
    }

    func createGuidedStarterLayout(name: String, preset: LayoutPreset) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? nextStarterLayoutName() : trimmed
        let display = editor.currentSetupDisplay
        var layout = SavedLayout.starterThreeZone(name: finalName, display: display)
        ZonePartitionEngine.applyPreset(preset, to: &layout)
        layout.setTargetDisplay(display, for: activeSetupProfile)

        // Pre-assign up to 3 running apps from the tray if available.
        for (idx, zone) in layout.zones.enumerated() where idx < editor.trayApps.count {
            ZonePartitionEngine.assignApp(editor.trayApps[idx], toZone: zone.id, in: &layout)
        }

        do {
            library = try configStore.saveLayout(layout, in: library)
            selectedLayoutID = layout.id
            editor.loadLayout(layout)
            editor.statusBanner = "Guided starter layout '\(layout.name)' ready — click Apply (or Review…) when you're set."
            completeFirstRunOnboarding()
        } catch {
            editor.errorBanner = error.localizedDescription
        }
    }

    // MARK: - Quick placements (Phase 3 / Phase 5)

    @discardableResult
    func performQuickPlacement(_ placement: QuickPlacement) -> WindowMoveOutcome {
        refreshPermissionStatus()
        guard isAccessibilityTrusted else {
            let outcome = WindowMoveOutcome.permissionMissing
            selectedQuickActionMessage = outcome.summaryText
            editor.errorBanner = outcome.summaryText
            CofferLog.apply.error("Quick placement blocked: \(outcome.summaryText, privacy: .public)")
            announce(outcome.summaryText, isError: true)
            return outcome
        }

        guard let focused = windowManager.focusedEligibleWindow() else {
            let outcome = WindowMoveOutcome.noEligibleFocusedWindow
            selectedQuickActionMessage = outcome.summaryText
            editor.errorBanner = outcome.summaryText
            CofferLog.apply.notice("Quick placement: \(outcome.summaryText, privacy: .public)")
            announce(outcome.summaryText, isError: true)
            return outcome
        }

        let displays = windowManager.connectedDisplays()
        guard let targetDisplay = DisplayGeometry.display(containing: focused.frame, in: displays) else {
            let outcome = WindowMoveOutcome.displayUnavailable(.builtInPreview)
            selectedQuickActionMessage = outcome.summaryText
            return outcome
        }

        let priorFrame = focused.frame
        let normalized = DisplayGeometry.normalizedRect(for: placement)
        let targetRect = DisplayGeometry.screenRect(for: normalized, in: targetDisplay.usableFrame)
        let outcome = windowManager.setWindowFrame(focused, to: targetRect)
        selectedQuickActionMessage = outcome.summaryText
        if outcome.isSuccess {
            lastUndoTransaction = LayoutUndoTransaction(
                layoutID: "quick-snap-\(placement.rawValue)",
                layoutName: "Snap \(placement.shortLabel)",
                appliedAt: Date(),
                priorWindows: [
                    LayoutUndoTransaction.PriorWindowState(window: focused, priorFrame: priorFrame),
                ]
            )
            editor.statusBanner = outcome.summaryText
            editor.errorBanner = nil
        } else {
            editor.errorBanner = outcome.summaryText
            CofferLog.apply.error("Quick placement failed: \(outcome.summaryText, privacy: .public)")
            announce(outcome.summaryText, isError: true)
        }
        return outcome
    }

    // MARK: - Phase 4: Apply preflight, confirmation, and single-step Undo

    func beginApplyPreflightForCurrentDraft() {
        if editor.hasUnsavedChanges {
            guard saveCurrentDraft() else { return }
        }
        beginApplyPreflight(for: editor.draft)
    }

    /// Menu-bar / editor primary Apply: review when the plan needs a choice, otherwise place immediately.
    /// Opens the editor when review is required so the preflight sheet has a host.
    @discardableResult
    func applyOrReviewLayout(
        _ layout: SavedLayout? = nil,
        presentEditorForReview: Bool = true
    ) -> LayoutApplyExecutionReport? {
        guard !isLaunchingApps else { return nil }
        let targetLayout: SavedLayout
        if let layout {
            targetLayout = layout
        } else {
            if editor.hasUnsavedChanges {
                guard saveCurrentDraft() else { return nil }
            }
            targetLayout = editor.draft
        }

        refreshPermissionStatus()
        guard isAccessibilityTrusted else {
            let msg = WindowMoveOutcome.permissionMissing.summaryText
            editor.errorBanner = msg
            selectedQuickActionMessage = msg
            announce(msg, isError: true)
            return nil
        }

        if let slices = targetLayout.secondaryScreenSlices, !slices.isEmpty {
            return applyLayoutImmediately(targetLayout)
        }

        let plan = LayoutApplyCoordinator.buildPreflightPlan(
            for: targetLayout,
            profile: activeSetupProfile,
            defaultSoftFocus: library.config.preferences.softFocusByDefault,
            windowManager: windowManager
        )

        if plan.needsHumanReview {
            activePreflightPlan = plan
            if presentEditorForReview {
                if !editor.hasUnsavedChanges {
                    selectLayout(id: targetLayout.id, forceDiscardUnsaved: false)
                }
                openEditor()
            }
            return nil
        }

        activePreflightPlan = plan
        return confirmAndExecutePreflight()
    }

    /// Direct one-click apply from the editor or menu bar:
    /// Auto-selects the primary/largest window when an app has multiple windows and executes immediately with full Undo capture.
    /// Opens any assigned app that is not running (using its `launchTarget` when set), waits for its window,
    /// and then places it. Pass `launchMissingApps: false` (`coffer://apply?launch=false`) to skip that.
    @discardableResult
    func applyLayoutImmediately(
        _ layout: SavedLayout? = nil,
        launchMissingApps: Bool = true
    ) -> LayoutApplyExecutionReport? {
        guard !isLaunchingApps else { return nil }
        let targetLayout: SavedLayout
        if let layout {
            targetLayout = layout
        } else {
            if editor.hasUnsavedChanges {
                guard saveCurrentDraft() else { return nil }
            }
            targetLayout = editor.draft
        }

        refreshPermissionStatus()
        guard isAccessibilityTrusted else {
            let msg = WindowMoveOutcome.permissionMissing.summaryText
            editor.errorBanner = msg
            selectedQuickActionMessage = msg
            CofferLog.apply.error("Apply blocked: \(msg, privacy: .public)")
            announce(msg, isError: true)
            return nil
        }

        // If the layout has `secondaryScreenSlices`, execute across all spanned screens in one atomic transaction.
        if let slices = targetLayout.secondaryScreenSlices, !slices.isEmpty {
            if launchMissingApps {
                launchMissingAssignedApps(in: targetLayout)
            }
            let report = LayoutApplyCoordinator.executeSpanningLayouts(
                [targetLayout],
                profile: activeSetupProfile,
                defaultSoftFocus: library.config.preferences.softFocusByDefault,
                windowManager: windowManager
            )
            if let undo = report.undoTransaction {
                lastUndoTransaction = undo
            }
            selectedQuickActionMessage = report.summaryBanner
            editor.statusBanner = report.summaryBanner
            logApply(report)
            announce(report.summaryBanner, isError: !report.failedOutcomes.isEmpty, offerUndo: true)
            return report
        }

        var plan = LayoutApplyCoordinator.buildPreflightPlan(
            for: targetLayout,
            profile: activeSetupProfile,
            defaultSoftFocus: library.config.preferences.softFocusByDefault,
            windowManager: windowManager
        )

        // Only look for apps to open when the plan found some missing, so a normal apply scans windows once.
        if launchMissingApps, !plan.missingApps.isEmpty, launchMissingAssignedApps(in: targetLayout) > 0 {
            plan = LayoutApplyCoordinator.buildPreflightPlan(
                for: targetLayout,
                profile: activeSetupProfile,
                defaultSoftFocus: library.config.preferences.softFocusByDefault,
                windowManager: windowManager
            )
        }

        // For direct apply, automatically pick the largest window for any multi-window app so it doesn't silently skip.
        for idx in plan.items.indices {
            if case .ambiguous(let app, let candidates, let selectedID, let rect) = plan.items[idx].status,
               selectedID == nil,
               let primary = candidates.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) {
                plan.items[idx].status = .ambiguous(
                    app: app,
                    candidates: candidates,
                    selectedWindowID: primary.id,
                    targetFrame: rect
                )
            }
        }

        activePreflightPlan = plan
        return confirmAndExecutePreflight()
    }

    func resolvedDisplayForLayout(_ layout: SavedLayout, profile: SetupProfile? = nil) -> ConnectedDisplay? {
        DisplayGeometry.resolveDisplay(
            for: layout,
            profile: profile ?? activeSetupProfile,
            connected: connectedDisplaysList
        )
    }

    func allDisplaysDefaultDisplayID(for layout: SavedLayout, profile: SetupProfile? = nil) -> (id: String, name: String)? {
        let effectiveProfile = profile ?? activeSetupProfile
        if let connected = resolvedDisplayForLayout(layout, profile: effectiveProfile) {
            return (connected.id, connected.reference.localizedName)
        }
        let ref = layout.resolvedTargetDisplay(for: effectiveProfile)
        let fallbackID = ref.displayUUID ?? "\(ref.localizedName)-\(ref.pixelWidth)x\(ref.pixelHeight)"
        return (fallbackID, ref.localizedName)
    }

    func isPinnedAllDisplaysDefault(_ layout: SavedLayout, profile: SetupProfile? = nil) -> Bool {
        let effectiveProfile = profile ?? activeSetupProfile
        guard let target = allDisplaysDefaultDisplayID(for: layout, profile: effectiveProfile) else {
            return false
        }
        return library.config.preferences.defaultAllDisplaysLayoutID(
            for: effectiveProfile,
            modeID: activeWorkspaceModeID,
            displayID: target.id
        ) == layout.id
    }

    func togglePinnedAllDisplaysDefault(for layout: SavedLayout) {
        guard let target = allDisplaysDefaultDisplayID(for: layout) else { return }
        var prefs = library.config.preferences
        let currentModeID = activeWorkspaceModeID
        let currentlyPinned = prefs.defaultAllDisplaysLayoutID(
            for: activeSetupProfile,
            modeID: currentModeID,
            displayID: target.id
        ) == layout.id
        if currentlyPinned {
            prefs.setDefaultAllDisplaysLayoutID(
                nil,
                for: activeSetupProfile,
                modeID: currentModeID,
                displayID: target.id
            )
            let msg = "Cleared '\(layout.name)' as default for \(target.name)"
            selectedQuickActionMessage = msg
            editor.statusBanner = msg
        } else {
            prefs.setDefaultAllDisplaysLayoutID(
                layout.id,
                for: activeSetupProfile,
                modeID: currentModeID,
                displayID: target.id
            )
            let msg = "Pinned '\(layout.name)' as default for \(target.name) in Apply All"
            selectedQuickActionMessage = msg
            editor.statusBanner = msg
        }
        _ = persistPreferences(prefs)
    }

    // MARK: - Opt-in Workspace Modes

    func mode(for layout: SavedLayout) -> WorkspaceMode? {
        guard let modeID = layout.modeID else { return nil }
        return workspaceModes.first(where: { $0.id == modeID })
    }

    func layoutCount(inMode modeID: String) -> Int {
        library.layouts.filter { $0.modeID == modeID }.count
    }

    func setActiveWorkspaceMode(_ modeID: String?) {
        let resolved: String?
        if let modeID, workspaceModes.contains(where: { $0.id == modeID }) {
            resolved = modeID
        } else {
            resolved = nil
        }
        guard library.config.preferences.activeWorkspaceModeID != resolved else { return }
        var prefs = library.config.preferences
        prefs.activeWorkspaceModeID = resolved
        _ = persistPreferences(prefs)
    }

    @discardableResult
    func createWorkspaceMode(name: String, colorName: String? = nil, activate: Bool = false) -> WorkspaceMode? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var prefs = library.config.preferences
        if let existing = prefs.workspaceModes.first(where: {
            $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            if activate {
                prefs.activeWorkspaceModeID = existing.id
                _ = persistPreferences(prefs)
            }
            return existing
        }

        let palette = WorkspaceMode.defaultPalette
        let resolvedColor = colorName ?? palette[prefs.workspaceModes.count % palette.count]
        let created = WorkspaceMode(name: trimmed, colorName: resolvedColor)
        prefs.workspaceModes.append(created)
        if activate {
            prefs.activeWorkspaceModeID = created.id
        }
        _ = persistPreferences(prefs)
        return created
    }

    func renameWorkspaceMode(id: String, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var prefs = library.config.preferences
        guard let idx = prefs.workspaceModes.firstIndex(where: { $0.id == id }) else { return }
        let duplicatesOther = prefs.workspaceModes.contains {
            $0.id != id && $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
        }
        guard !duplicatesOther else { return }
        prefs.workspaceModes[idx].name = trimmed
        _ = persistPreferences(prefs)
    }

    func updateWorkspaceModeColor(id: String, colorName: String) {
        var prefs = library.config.preferences
        guard let idx = prefs.workspaceModes.firstIndex(where: { $0.id == id }) else { return }
        prefs.workspaceModes[idx].colorName = colorName
        _ = persistPreferences(prefs)
    }

    func deleteWorkspaceMode(id: String) {
        var prefs = library.config.preferences
        guard prefs.workspaceModes.contains(where: { $0.id == id }) else { return }
        prefs.workspaceModes.removeAll { $0.id == id }
        if prefs.activeWorkspaceModeID == id {
            prefs.activeWorkspaceModeID = nil
        }
        prefs.removeDefaultAllDisplaysEntries(forModeID: id)
        _ = persistPreferences(prefs)

        for layout in library.layouts where layout.modeID == id {
            var updated = layout
            updated.modeID = nil
            if let next = try? configStore.saveLayout(updated, in: library) {
                library = next
                if editor.draft.id == updated.id, !editor.hasUnsavedChanges {
                    editor.markSaved(updated)
                }
            }
        }
        if editor.draft.modeID == id {
            editor.setModeID(nil)
        }
    }

    func allDisplaysPlan(
        for profile: SetupProfile? = nil,
        connected: [ConnectedDisplay]? = nil
    ) -> AllDisplaysPlan {
        let effectiveProfile = profile ?? activeSetupProfile
        let displays = connected ?? connectedDisplaysList
        let modeFilterID = activeWorkspaceModeID
        let eligibleLayouts = visibleLayouts.filter { !allAssignments(in: $0).isEmpty }

        var coveredScreenIDs = Set<String>()
        var chosenLayouts: [SavedLayout] = []
        var chosenLayoutIDs = Set<String>()
        var assignmentsByDisplayID: [String: AllDisplaysAssignment] = [:]

        func claim(_ layout: SavedLayout, for display: ConnectedDisplay, isPinned: Bool) {
            guard coveredScreenIDs.insert(display.id).inserted else { return }
            chosenLayouts.append(layout)
            chosenLayoutIDs.insert(layout.id)
            assignmentsByDisplayID[display.id] = AllDisplaysAssignment(
                display: display,
                layout: layout,
                isPinnedDefault: isPinned,
                isSecondarySlice: false
            )
            if let slices = layout.secondaryScreenSlices {
                for slice in slices {
                    if let sliceDisplay = DisplayGeometry.matchDisplayWithDetails(
                        slice.display,
                        in: displays,
                        excludingDisplayIDs: coveredScreenIDs
                    )?.display {
                        coveredScreenIDs.insert(sliceDisplay.id)
                        assignmentsByDisplayID[sliceDisplay.id] = AllDisplaysAssignment(
                            display: sliceDisplay,
                            layout: layout,
                            isPinnedDefault: isPinned,
                            isSecondarySlice: true
                        )
                    }
                }
            }
        }

        // Pass 1: Pinned defaults first.
        for display in displays where !coveredScreenIDs.contains(display.id) {
            guard let pinnedID = library.config.preferences.defaultAllDisplaysLayoutID(
                for: effectiveProfile,
                modeID: modeFilterID,
                displayID: display.id
            ),
                  let layout = eligibleLayouts.first(where: { $0.id == pinnedID && !chosenLayoutIDs.contains($0.id) }),
                  DisplayGeometry.resolveDisplayWithDetails(
                      for: layout,
                      profile: effectiveProfile,
                      connected: displays
                  )?.display.id == display.id
            else {
                continue
            }
            claim(layout, for: display, isPinned: true)
        }

        // Pass 2: List order for remaining displays — avoiding hijacking other screens via role fallback.
        for layout in eligibleLayouts where !chosenLayoutIDs.contains(layout.id) {
            guard let natural = DisplayGeometry.resolveDisplayWithDetails(
                for: layout,
                profile: effectiveProfile,
                connected: displays
            )?.display else {
                continue
            }
            if !coveredScreenIDs.contains(natural.id) {
                claim(layout, for: natural, isPinned: false)
            } else if layout.resolvedTargetDisplay(for: effectiveProfile).displayUUID == nil,
                      let fallbackIdentical = DisplayGeometry.matchDisplayWithDetails(
                          layout.resolvedTargetDisplay(for: effectiveProfile),
                          in: displays,
                          excludingDisplayIDs: coveredScreenIDs,
                          allowRoleFallback: false
                      )?.display,
                      !coveredScreenIDs.contains(fallbackIdentical.id) {
                claim(layout, for: fallbackIdentical, isPinned: false)
            }
        }

        let orderedAssignments = displays.compactMap { assignmentsByDisplayID[$0.id] }
        return AllDisplaysPlan(
            connectedDisplays: displays,
            assignments: orderedAssignments,
            chosenLayouts: chosenLayouts,
            activeModeName: activeWorkspaceMode?.name
        )
    }

    /// Arranges all connected monitors simultaneously by applying the pinned or first matching workspace for each connected screen in the active setup profile,
    /// capturing a single unified Undo transaction across all monitors.
    @discardableResult
    func applyAllScreensForActiveSetup(launchMissingApps: Bool = true) -> LayoutApplyExecutionReport? {
        refreshPermissionStatus()
        guard isAccessibilityTrusted else {
            let msg = WindowMoveOutcome.permissionMissing.summaryText
            editor.errorBanner = msg
            selectedQuickActionMessage = msg
            return nil
        }

        let liveDisplays = Self.sortDisplaysLeftToRight(windowManager.connectedDisplays())
        let plan = allDisplaysPlan(for: activeSetupProfile, connected: liveDisplays)
        var chosenLayouts = plan.chosenLayouts
        if chosenLayouts.isEmpty {
            chosenLayouts = [editor.draft]
        }

        if launchMissingApps, !isLaunchingApps {
            for layout in chosenLayouts { _ = launchMissingAssignedApps(in: layout) }
        }

        let report = LayoutApplyCoordinator.executeSpanningLayouts(
            chosenLayouts,
            profile: activeSetupProfile,
            defaultSoftFocus: library.config.preferences.softFocusByDefault,
            windowManager: windowManager
        )
        if let undo = report.undoTransaction {
            lastUndoTransaction = undo
        }
        selectedQuickActionMessage = report.summaryBanner
        editor.statusBanner = report.summaryBanner
        logApply(report)
        announce(report.summaryBanner, isError: !report.failedOutcomes.isEmpty, offerUndo: true)
        return report
    }

    func beginApplyPreflight(for layout: SavedLayout) {
        refreshPermissionStatus()
        guard isAccessibilityTrusted else {
            let msg = WindowMoveOutcome.permissionMissing.summaryText
            editor.errorBanner = msg
            selectedQuickActionMessage = msg
            return
        }

        activePreflightPlan = LayoutApplyCoordinator.buildPreflightPlan(
            for: layout,
            profile: activeSetupProfile,
            defaultSoftFocus: library.config.preferences.softFocusByDefault,
            windowManager: windowManager
        )
    }

    func updatePreflightFallbackDisplay(_ display: ConnectedDisplay) {
        guard let current = activePreflightPlan else { return }
        var selections: [String: String] = [:]
        for item in current.items {
            if case .ambiguous(_, _, let selectedID, _) = item.status, let selectedID {
                selections[item.zone.id] = selectedID
            }
        }
        var rebuilt = LayoutApplyCoordinator.buildPreflightPlan(
            for: current.layout,
            profile: current.profile,
            defaultSoftFocus: current.softFocusEnabled,
            windowManager: windowManager,
            selectedFallbackDisplay: display,
            ambiguousSelectionsByZoneID: selections
        )
        rebuilt.rememberFallbackChoice = current.rememberFallbackChoice
        activePreflightPlan = rebuilt
    }

    func setPreflightRememberFallback(_ remember: Bool) {
        activePreflightPlan?.rememberFallbackChoice = remember
    }

    func setPreflightSoftFocus(_ enabled: Bool) {
        activePreflightPlan?.softFocusEnabled = enabled
    }

    func selectAmbiguousWindowInPreflight(zoneID: String, windowID: String?) {
        guard var plan = activePreflightPlan,
              let idx = plan.items.firstIndex(where: { $0.zone.id == zoneID }),
              case .ambiguous(let app, let candidates, _, let rect) = plan.items[idx].status else {
            return
        }
        plan.items[idx].status = .ambiguous(
            app: app,
            candidates: candidates,
            selectedWindowID: windowID,
            targetFrame: rect
        )
        activePreflightPlan = plan
    }

    func cancelApplyPreflight() {
        activePreflightPlan = nil
    }

    /// Explicitly launches missing assigned apps from the preflight sheet (opening any configured `launchTarget` repo/URL)
    /// and refreshes `activePreflightPlan` in place without auto-launching during normal apply.
    @discardableResult
    func launchMissingAppsInPreflight() -> Int {
        guard let plan = activePreflightPlan else { return 0 }
        let count = launchMissingAssignedApps(in: plan.layout)
        var selections: [String: String] = [:]
        for item in plan.items {
            if case .ambiguous(_, _, let selectedID, _) = item.status, let selectedID {
                selections[item.zone.id] = selectedID
            }
        }
        var rebuilt = LayoutApplyCoordinator.buildPreflightPlan(
            for: plan.layout,
            profile: plan.profile,
            defaultSoftFocus: plan.softFocusEnabled,
            windowManager: windowManager,
            selectedFallbackDisplay: plan.userSelectedFallbackDisplay,
            ambiguousSelectionsByZoneID: selections
        )
        rebuilt.rememberFallbackChoice = plan.rememberFallbackChoice
        activePreflightPlan = rebuilt
        return count
    }

    private func allAssignments(in layout: SavedLayout) -> [AppAssignment] {
        layout.assignments + (layout.secondaryScreenSlices?.flatMap(\.assignments) ?? [])
    }

    @discardableResult
    private func launchMissingAssignedApps(in layout: SavedLayout) -> Int {
        let assignments = allAssignments(in: layout)
        let assignedBundles = Set(assignments.map { $0.app.bundleIdentifier.lowercased() })
        guard !assignedBundles.isEmpty else { return 0 }
        let openWindows = windowManager.enumerateEligibleWindows(bundleIdentifiers: assignedBundles)
        let openBundles = Set(openWindows.map { $0.bundleIdentifier.lowercased() })

        var launchedCount = 0
        var coldLaunchedBundles = Set<String>()
        for assignment in assignments {
            let bundleKey = assignment.app.bundleIdentifier.lowercased()
            let needsLaunch: Bool = {
                if !openBundles.contains(bundleKey) {
                    return true
                }
                if let hint = assignment.windowTitleHint?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !hint.isEmpty {
                    let hasMatchingWindow = openWindows.contains {
                        $0.bundleIdentifier.lowercased() == bundleKey &&
                        $0.disambiguationLabel.localizedCaseInsensitiveContains(hint)
                    }
                    return !hasMatchingWindow && assignment.launchTarget != nil
                }
                return false
            }()

            if needsLaunch,
               windowManager.launchApplicationIfNeeded(
                   bundleIdentifier: assignment.app.bundleIdentifier,
                   launchTarget: assignment.launchTarget
               ) {
                launchedCount += 1
                if !openBundles.contains(bundleKey) {
                    coldLaunchedBundles.insert(bundleKey)
                }
            }
        }

        waitForWindows(ofBundles: coldLaunchedBundles, names: coldLaunchedNames(in: layout, bundles: coldLaunchedBundles))
        return launchedCount
    }

    private func coldLaunchedNames(in layout: SavedLayout, bundles: Set<String>) -> [String] {
        allAssignments(in: layout)
            .filter { bundles.contains($0.app.bundleIdentifier.lowercased()) }
            .map(\.app.displayName)
    }

    /// Pumps the run loop (so the UI stays alive) until every cold-launched app has a window, or the timeout passes.
    private func waitForWindows(ofBundles bundles: Set<String>, names: [String]) {
        guard !bundles.isEmpty, launchWaitTimeout > 0 else { return }
        isLaunchingApps = true
        defer { isLaunchingApps = false }
        selectedQuickActionMessage = "Opening \(names.joined(separator: ", "))…"

        let deadline = Date().addingTimeInterval(launchWaitTimeout)
        func allHaveWindows() -> Bool {
            let open = Set(windowManager.enumerateEligibleWindows(bundleIdentifiers: bundles).map { $0.bundleIdentifier.lowercased() })
            return bundles.isSubset(of: open)
        }
        while !allHaveWindows(), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        // New windows often resize themselves once they finish restoring. Give them a beat before placing.
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    }

    @discardableResult
    func confirmAndExecutePreflight() -> LayoutApplyExecutionReport? {
        guard let plan = activePreflightPlan else { return nil }
        activePreflightPlan = nil

        // Persist remembered display fallback if the target display was disconnected and the user asked to remember it.
        if plan.resolvedDisplay == nil,
           plan.rememberFallbackChoice,
           let chosen = plan.userSelectedFallbackDisplay {
            var updatedLayout = plan.layout
            updatedLayout.setRememberedFallback(chosen.reference, for: plan.profile)
            updatedLayout.updatedAt = Date()
            do {
                library = try configStore.saveLayout(updatedLayout, in: library)
                if selectedLayoutID == updatedLayout.id {
                    editor.loadLayout(updatedLayout)
                }
            } catch {
                CofferLog.config.error("Could not remember fallback display for '\(updatedLayout.name, privacy: .public)': \(error.localizedDescription, privacy: .public)")
                configDiagnosticMessage = "Could not remember the fallback display: \(error.localizedDescription)"
            }
        }

        let report = LayoutApplyCoordinator.executeConfirmedPlan(plan, windowManager: windowManager)
        if let undo = report.undoTransaction {
            lastUndoTransaction = undo
        }

        // If the layout has Screen Blocking configured (`blockOtherDisplays` or blocked zones), activate it too.
        if plan.layout.effectiveScreenBlocking.blockOtherDisplays || !plan.layout.blockedZones.isEmpty {
            let regions = ScreenBlockPlanner.plannedRegions(
                for: plan.layout,
                profile: plan.profile,
                connectedDisplays: windowManager.connectedDisplays()
            )
            if !regions.isEmpty {
                screenBlocker.activate(regions: regions) { [weak self] in
                    self?.deactivateScreenBlocking()
                }
                isScreenBlockingActive = screenBlocker.isBlockingActive
            }
        }

        selectedQuickActionMessage = report.summaryBanner
        if report.failedOutcomes.isEmpty {
            editor.statusBanner = report.summaryBanner
            editor.errorBanner = nil
        } else {
            editor.errorBanner = report.summaryBanner
        }
        logApply(report)
        announce(report.summaryBanner, isError: !report.failedOutcomes.isEmpty, offerUndo: true)
        return report
    }

    @discardableResult
    func undoLastLayoutApplication() -> LayoutUndoExecutionReport? {
        guard let transaction = lastUndoTransaction else { return nil }
        let report = LayoutApplyCoordinator.executeUndo(transaction, windowManager: windowManager)
        lastUndoTransaction = nil
        selectedQuickActionMessage = report.summaryBanner
        editor.statusBanner = report.summaryBanner
        CofferLog.apply.info("\(report.summaryBanner, privacy: .public)")
        for failure in report.failedOutcomes {
            CofferLog.apply.error("Undo restore failed: \(failure.summaryText, privacy: .public)")
        }
        announce(report.summaryBanner, isError: !report.failedOutcomes.isEmpty)
        return report
    }

    /// Rotates app assignments clockwise across the current layout's zones and immediately applies the rotated workspace.
    @discardableResult
    func rotateActiveLayoutAndApply() -> LayoutApplyExecutionReport? {
        editor.rotateZoneAppsClockwise()
        _ = saveCurrentDraft()
        return applyLayoutImmediately(editor.draft)
    }

    // MARK: - Capture from screen

    func captureCurrentScreenIntoDraft() {
        refreshPermissionStatus()
        guard isAccessibilityTrusted else {
            editor.errorBanner = "Grant Accessibility access first so Coffer can inspect window frames on your screen."
            return
        }

        let displays = windowManager.connectedDisplays()
        let targetDisplay = DisplayGeometry.resolveDisplay(
            for: editor.draft,
            profile: activeSetupProfile,
            connected: displays
        ) ?? DisplayGeometry.mainDisplay(in: displays) ?? displays.first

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

        captured.id = UUID().uuidString.lowercased()
        captured.modeID = activeWorkspaceModeID
        editor.loadCapturedDraft(captured)
    }

    /// Assigns currently visible unassigned apps into empty zones of the current draft
    /// without replacing the partition (Raycast "Add Visible Windows" analogue).
    func addVisibleWindowsToCurrentDraft() {
        refreshPermissionStatus()
        guard isAccessibilityTrusted else {
            editor.errorBanner = "Grant Accessibility access first so Coffer can inspect window frames on your screen."
            return
        }

        let displays = windowManager.connectedDisplays()
        let targetDisplay = DisplayGeometry.resolveDisplay(
            for: editor.draft,
            profile: activeSetupProfile,
            connected: displays
        ) ?? DisplayGeometry.mainDisplay(in: displays) ?? displays.first

        guard let display = targetDisplay else {
            editor.errorBanner = "No connected display found."
            return
        }

        let emptyBefore = editor.draft.zones.filter {
            !$0.isScreenBlocked && ZonePartitionEngine.assignedApp(forZone: $0.id, in: editor.draft) == nil
        }.count
        guard emptyBefore > 0 else {
            editor.errorBanner = "No empty zones to fill. Split a zone first, or Capture to start a new draft."
            return
        }

        var next = editor.draft
        let filled = ScreenArrangementCapture.fillUnassignedZones(
            in: &next,
            from: windowManager.enumerateEligibleWindows(),
            on: display
        )
        guard filled > 0 else {
            editor.errorBanner = "No unassigned visible apps on \(display.reference.localizedName) to add."
            return
        }
        editor.applyFilledDraft(next, filledCount: filled)
    }

    // MARK: - Screen Blocking

    func toggleScreenBlocking() {
        if isScreenBlockingActive {
            deactivateScreenBlocking()
        } else {
            activateScreenBlocking()
        }
    }

    @discardableResult
    func activateScreenBlocking() -> Bool {
        let displays = windowManager.connectedDisplays()
        let regions = ScreenBlockPlanner.plannedRegions(
            for: editor.draft,
            profile: activeSetupProfile,
            connectedDisplays: displays
        )
        guard !regions.isEmpty else {
            let message = "Mark at least one zone as Blocked (or enable 'Block other screens' with a second display) to use Screen Blocking."
            editor.errorBanner = message
            selectedQuickActionMessage = message
            return false
        }
        screenBlocker.activate(regions: regions) { [weak self] in
            self?.deactivateScreenBlocking()
        }
        isScreenBlockingActive = screenBlocker.isBlockingActive
        let summary = "Screen Blocking active on \(regions.count) region(s) — click Unblock or press Esc."
        editor.statusBanner = summary
        selectedQuickActionMessage = summary
        return isScreenBlockingActive
    }

    func deactivateScreenBlocking() {
        screenBlocker.deactivate()
        isScreenBlockingActive = false
        let summary = "Screen Blocking turned off."
        editor.statusBanner = summary
        selectedQuickActionMessage = summary
    }

    // MARK: - Export / Import / Reveal Config (Phase 6)

    func revealConfigFolderInFinder() {
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: configRootURL.path)
    }

    func exportCurrentLayoutInteractive() {
        do {
            let data = try configStore.encodeExportedLayout(editor.draft, connectedDisplays: connectedDisplaysList)
            let panel = NSSavePanel()
            panel.title = "Export Coffer Layout"
            panel.nameFieldStringValue = "\(editor.draft.name).coffer.json"
            panel.allowedContentTypes = [.json]
            if panel.runModal() == .OK, let url = panel.url {
                try data.write(to: url, options: [.atomic])
                editor.statusBanner = "Exported '\(editor.draft.name)' to \(url.lastPathComponent)"
            }
        } catch {
            editor.errorBanner = error.localizedDescription
        }
    }

    func importLayoutInteractive() {
        let panel = NSOpenPanel()
        panel.title = "Import Coffer Layout"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importLayout(from: url)
    }

    /// Imports a `.coffer.json` file (portable, exported or saved format) into the library.
    /// Returns `true` when a new layout was added. Used by the editor menu and `coffer import`.
    @discardableResult
    func importLayout(from url: URL) -> Bool {
        do {
            let data = try Data(contentsOf: url)
            let beforeIDs = Set(library.layouts.map(\.id))
            do {
                library = try configStore.importExportedLayout(from: data, in: library)
            } catch ConfigStoreError.invalidImportNameCollision(let collidingName) {
                let fallbackName = nextImportedName(base: collidingName)
                library = try configStore.importExportedLayout(
                    from: data,
                    overrideName: fallbackName,
                    in: library
                )
            }
            if let imported = library.layouts.first(where: { !beforeIDs.contains($0.id) }) {
                selectedLayoutID = imported.id
                editor.loadLayout(imported)
                editor.statusBanner = "Imported '\(imported.name)' into ~/.config/coffer"
                noteQuickAction("Imported '\(imported.name)'.")
                return true
            }
            noteQuickAction("Nothing was imported.")
            return false
        } catch {
            editor.errorBanner = "Import failed: \(error.localizedDescription)"
            noteQuickAction("Import failed: \(error.localizedDescription)")
            return false
        }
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
            let liveDisplays = windowManager.connectedDisplays()
            let defaultDisplay = DisplayGeometry.mainDisplay(in: liveDisplays)?.reference ?? .builtInPreview
            var layout = SavedLayout.starterThreeZone(name: proposed, display: defaultDisplay)
            layout.modeID = activeWorkspaceModeID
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
            if library.config.preferences.defaultAllDisplaysLayoutIDs.values.contains(id) {
                var prefs = library.config.preferences
                prefs.removeDefaultAllDisplaysLayoutID(id)
                _ = persistPreferences(prefs)
            }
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
        var toSave = editor.draft

        // Validate shortcut chord before persisting if one is set.
        if let shortcut = toSave.shortcut {
            let existingBindings: [(owner: String, chord: String)] = [
                ("Toggle Editor", library.config.shortcuts.toggleEditor.chord),
                ("Undo", library.config.shortcuts.resolvedUndoChord),
                ("Screen Blocking", library.config.shortcuts.resolvedScreenBlockChord),
            ]
            + QuickPlacement.allCases.map { ("Snap \($0.shortLabel)", $0.chord) }
            + library.layouts
                .filter { $0.id != toSave.id }
                .compactMap { layout in
                    layout.shortcut.map { (layout.name, $0.chord) }
                }

            if let problem = ShortcutValidator.validate(
                chord: shortcut.chord,
                ownerName: toSave.name,
                existingBindings: existingBindings,
                ignoreMatchingOwnerName: false
            ) {
                editor.errorBanner = problem.localizedDescription
                return false
            }
            toSave.shortcut = KeyboardShortcutBinding(chord: ShortcutValidator.normalize(shortcut.chord))
        }

        do {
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

    private func logApply(_ report: LayoutApplyExecutionReport) {
        CofferLog.apply.info("\(report.summaryBanner, privacy: .public)")
        for failure in report.failedOutcomes {
            CofferLog.apply.error("Move failed in '\(report.layoutName, privacy: .public)': \(failure.summaryText, privacy: .public)")
        }
        for app in report.skippedMissingApps {
            CofferLog.apply.notice("Not open: \(app.displayName, privacy: .public)")
        }
    }

    /// Saves preferences and reports a failure instead of dropping it. Returns whether the write succeeded.
    @discardableResult
    private func persistPreferences(_ prefs: CofferPreferences) -> Bool {
        do {
            library = try configStore.savePreferences(prefs, in: library)
            return true
        } catch {
            CofferLog.config.error("Could not save preferences: \(error.localizedDescription, privacy: .public)")
            configDiagnosticMessage = "Could not save preferences: \(error.localizedDescription)"
            return false
        }
    }

    /// Shows a floating result when the action started outside Coffer (global shortcut, `coffer://`, MCP).
    /// While Coffer is frontmost the editor banner and menu-bar popover already show it.
    private func announce(_ message: String, isError: Bool, offerUndo: Bool = false) {
        guard !isRunningUnderXCTest, !NSApp.isActive else { return }
        if offerUndo, canUndoLastApply {
            resultToast.show(message, isError: isError, actionTitle: "Undo") { [weak self] in
                _ = self?.undoLastLayoutApplication()
            }
        } else {
            resultToast.show(message, isError: isError)
        }
    }

    /// Invoked on app activation / user demand to pick up external dotfiles edits safely.
    func refreshFromConfigOnDisk() {
        switch configStore.reloadIfChangedOnDisk(isEditorDirty: isEditorDirty) {
        case .unchanged:
            break
        case .reloaded(let next):
            CofferLog.config.info("Reloaded \(next.layouts.count, privacy: .public) layouts after an external edit")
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
            CofferLog.config.notice("External config change deferred: the editor has unsaved edits")
            configDiagnosticMessage = "External config change detected. Save or Revert edits to reload from disk."
        case .rejectedInvalidExternalEdit(let message):
            CofferLog.config.error("Rejected invalid external config edit: \(message, privacy: .public)")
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
        let base = "Captured Workspace"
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

    private func nextImportedName(base: String) -> String {
        let existing = Set(library.layouts.map { $0.name.lowercased() })
        let candidate = "\(base) Imported"
        if !existing.contains(candidate.lowercased()) {
            return candidate
        }
        var n = 2
        while existing.contains("\(base) Imported \(n)".lowercased()) {
            n += 1
        }
        return "\(base) Imported \(n)"
    }
}
