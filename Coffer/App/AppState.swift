import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

/// Single source of truth for app shell, `~/.config/coffer/` library, canvas editor,
/// Accessibility window adapter, Screen Blocking, apply preflight, single-step Undo, and guided setup.
@MainActor
@Observable
final class AppState {
    enum EditorPresentation: String, CaseIterable, Identifiable {
        case menuBarPopover

        var id: String { rawValue }

        var title: String {
            switch self {
            case .menuBarPopover:
                return "Menu bar popover"
            }
        }
    }

    let editorPresentation: EditorPresentation = .menuBarPopover

    private let configStore: CofferConfigStore
    let windowManager: WindowManaging
    let screenBlocker: ScreenBlockerController
    let screenOverlayPreview: ScreenOverlayPreviewController
    private let hotkeyCenter = GlobalHotkeyCenter()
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
    var activeFocusMode: FocusModeKind = .none
    var activePreflightPlan: LayoutApplyPreflightPlan?
    var lastUndoTransaction: LayoutUndoTransaction?

    var selectedLayoutID: String?
    var selectedQuickActionMessage: String?
    var configDiagnosticMessage: String?

    var activeSetupProfile: SetupProfile {
        get { editor.activeSetupProfile }
        set { setActiveSetupProfile(newValue) }
    }

    var canUndoLastApply: Bool {
        lastUndoTransaction != nil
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
            editorVM.updateAvailableDisplays(liveDisplays)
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
            self.editor = LayoutEditorViewModel(initialLayout: fallbackLayout)
            self.configDiagnosticMessage = "Config load error: \(error.localizedDescription)"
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
        EditorPanelController.shared.show(appState: self)
    }

    func closeEditor() {
        isEditorOpen = false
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
        let failures = hotkeyCenter.register(GlobalHotkeyPlan.items(for: library)) { [weak self] kind in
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
    }

    func syncConnectedDisplays() {
        let sorted = Self.sortDisplaysLeftToRight(windowManager.connectedDisplays())
        connectedDisplaysList = sorted
        editor.updateAvailableDisplays(sorted.map(\.reference))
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

    // MARK: - Focus Mode & Time-of-Day Sync (Milestone 11 — Evaluated On Demand, Zero Polling)

    /// Returns the best matching workspace for `activeFocusMode` or the current local hour (`0...23`).
    func recommendedLayout(
        forHour hour: Int = Calendar.current.component(.hour, from: Date()),
        focusMode: FocusModeKind? = nil
    ) -> SavedLayout? {
        let mode = focusMode ?? activeFocusMode
        if mode != .none,
           let byFocus = library.layouts.first(where: { $0.focusSchedule?.matchesFocusMode(mode) == true }) {
            return byFocus
        }
        return library.layouts.first(where: { $0.focusSchedule?.matchesHour(hour) == true })
    }

    /// Activates a macOS Focus Mode in Coffer (triggered from menu bar, `coffer://focus?mode=work`, or Shortcuts.app).
    @discardableResult
    func activateFocusMode(_ mode: FocusModeKind, autoApply: Bool = true, currentHour: Int = Calendar.current.component(.hour, from: Date())) -> LayoutApplyExecutionReport? {
        activeFocusMode = mode
        if mode == .none {
            if isScreenBlockingActive {
                deactivateScreenBlocking()
            }
            selectedQuickActionMessage = "Focus Mode cleared."
            return nil
        }

        guard let matched = recommendedLayout(forHour: currentHour, focusMode: mode) else {
            selectedQuickActionMessage = "\(mode.title) active (bind a layout in Focus & Schedule menu to auto-stage)."
            return nil
        }

        if let preferredProfile = matched.focusSchedule?.preferredSetupProfile {
            setActiveSetupProfile(preferredProfile)
        }
        selectLayout(id: matched.id, forceDiscardUnsaved: true)

        guard autoApply else {
            selectedQuickActionMessage = "Recommended for \(mode.title): '\(matched.name)'"
            return nil
        }

        let report = applyLayoutImmediately(matched)
        if matched.focusSchedule?.autoShieldOnFocus == true {
            activateScreenBlocking()
        }
        return report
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

    func openEditorWalkthrough() {
        isShowingEditorWalkthrough = true
    }

    func completeEditorWalkthrough() {
        isShowingEditorWalkthrough = false
        var prefs = library.config.preferences
        guard !prefs.hasCompletedEditorWalkthrough else {
            revealMenuBarOnboardingIfNeeded()
            return
        }
        prefs.hasCompletedEditorWalkthrough = true
        if !persistPreferences(prefs) {
            library.config.preferences = prefs
        }
        revealMenuBarOnboardingIfNeeded()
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
            editor.statusBanner = "Guided starter layout '\(layout.name)' ready — click Review & Apply when you're set."
            completeGuidedOnboarding()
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

        let normalized = DisplayGeometry.normalizedRect(for: placement)
        let targetRect = DisplayGeometry.screenRect(for: normalized, in: targetDisplay.usableFrame)
        let outcome = windowManager.setWindowFrame(focused, to: targetRect)
        selectedQuickActionMessage = outcome.summaryText
        if outcome.isSuccess {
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

    /// Arranges all connected monitors simultaneously by applying the first matching workspace for each connected screen in the active setup profile,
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

        var chosenLayouts: [SavedLayout] = []
        var coveredScreenIDs = Set<String>()
        let connected = windowManager.connectedDisplays()

        for layout in library.layouts where !layout.assignments.isEmpty {
            if let resolved = DisplayGeometry.resolveDisplay(for: layout, profile: activeSetupProfile, connected: connected),
               coveredScreenIDs.insert(resolved.id).inserted {
                chosenLayouts.append(layout)
            }
        }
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

    @discardableResult
    private func launchMissingAssignedApps(in layout: SavedLayout) -> Int {
        let assignedBundles = Set(layout.assignments.map { $0.app.bundleIdentifier.lowercased() })
        guard !assignedBundles.isEmpty else { return 0 }
        let openWindows = windowManager.enumerateEligibleWindows(bundleIdentifiers: assignedBundles)
        let openBundles = Set(openWindows.map { $0.bundleIdentifier.lowercased() })

        var launchedCount = 0
        var coldLaunchedBundles = Set<String>()
        for assignment in layout.assignments {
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
        layout.assignments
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

        captured.id = UUID().uuidString.lowercased()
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
        ) ?? displays.first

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

    // MARK: - Export / Import / Reveal Config (Phase 6)

    func revealConfigFolderInFinder() {
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: configRootURL.path)
    }

    func exportCurrentLayoutInteractive() {
        do {
            let data = try configStore.encodeExportedLayout(editor.draft)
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
            }
        } catch {
            editor.errorBanner = "Import failed: \(error.localizedDescription)"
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
        var toSave = editor.draft

        // Validate shortcut chord before persisting if one is set.
        if let shortcut = toSave.shortcut {
            let existingBindings: [(owner: String, chord: String)] = [
                ("Toggle Editor", library.config.shortcuts.toggleEditor.chord),
                ("Undo", library.config.shortcuts.resolvedUndoChord),
                ("Screen Blocking", library.config.shortcuts.resolvedScreenBlockChord),
            ] + library.layouts
                .filter { $0.id != toSave.id }
                .compactMap { layout in
                    layout.shortcut.map { (layout.name, $0.chord) }
                }

            if let problem = ShortcutValidator.validate(
                chord: shortcut.chord,
                ownerName: toSave.name,
                existingBindings: existingBindings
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
