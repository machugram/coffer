import AppKit
import Foundation
import Observation

/// Observable state for the canvas-first layout editor:
/// - Regular vs Work setup profile screen routing
/// - Screen blocking (per-zone shield + secondary-display shield)
/// - Capture from screen drafts
/// - Gapless zone tools and drag/click app assignments
@MainActor
@Observable
final class LayoutEditorViewModel {
    private(set) var draft: SavedLayout
    private var savedBaseline: SavedLayout

    var activeSetupProfile: SetupProfile = .regular
    var selectedZoneID: String?
    var dropTargetZoneID: String?
    private var dropLoad: Progress?
    var availableDisplays: [DisplayReference]
    var trayApps: [AssignedApp]
    var statusBanner: String?
    var errorBanner: String?
    var isShowingDeleteConfirmation = false
    var isShowingPreviewSheet = false
    var pendingLayoutSwitchID: String?

    var hasUnsavedChanges: Bool {
        draft != savedBaseline
    }

    var currentSetupDisplay: DisplayReference {
        let desired = draft.resolvedTargetDisplay(for: activeSetupProfile)
        if let exact = availableDisplays.first(where: { $0 == desired }) {
            return exact
        }
        if let uuid = desired.displayUUID, !uuid.isEmpty,
           let byUUID = availableDisplays.first(where: { $0.displayUUID == uuid }) {
            return byUUID
        }
        if let fallback = draft.resolvedRememberedFallback(for: activeSetupProfile),
           let matchedFallback = availableDisplays.first(where: {
               $0 == fallback || ($0.displayUUID != nil && $0.displayUUID == fallback.displayUUID)
           }) {
            return matchedFallback
        }
        return availableDisplays.first ?? desired
    }

    var unpluggedTargetDisplayForActiveProfile: DisplayReference? {
        let desired = draft.resolvedTargetDisplay(for: activeSetupProfile)
        let isConnected = availableDisplays.contains { candidate in
            if let u1 = candidate.displayUUID, let u2 = desired.displayUUID, !u1.isEmpty, !u2.isEmpty {
                return u1 == u2
            }
            return candidate == desired
        }
        return isConnected ? nil : desired
    }

    var selectedZone: LayoutZone? {
        if let selectedZoneID,
           let match = draft.zones.first(where: { $0.id == selectedZoneID }) {
            return match
        }
        return draft.zones.first
    }

    var adjustableEdgesForSelectedZone: [ZoneEdge] {
        guard let zoneID = selectedZone?.id else { return [] }
        return ZonePartitionEngine.adjustableEdges(for: zoneID, in: draft)
    }

    var interiorDividers: [CanvasDivider] {
        ZonePartitionEngine.interiorDividers(in: draft)
    }

    nonisolated static let defaultDisplays: [DisplayReference] = [
        .builtInPreview,
        DisplayReference(
            displayUUID: "preview-studio-display",
            localizedName: "Studio Display (5K)",
            pixelWidth: 5120,
            pixelHeight: 2880,
            scaleFactor: 2.0
        ),
        DisplayReference(
            displayUUID: "preview-ultrawide",
            localizedName: "Ultrawide 34\"",
            pixelWidth: 3440,
            pixelHeight: 1440,
            scaleFactor: 1.0
        ),
    ]

    nonisolated static let previewApps: [AssignedApp] = [
        AssignedApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"),
        AssignedApp(bundleIdentifier: "com.todesktop.230313mzl4w4u92", displayName: "Cursor"),
        AssignedApp(bundleIdentifier: "com.apple.Terminal", displayName: "Terminal"),
        AssignedApp(bundleIdentifier: "com.apple.Notes", displayName: "Notes"),
        AssignedApp(bundleIdentifier: "com.apple.mail", displayName: "Mail"),
    ]

    init(
        initialLayout: SavedLayout = .starterThreeZone(),
        displays: [DisplayReference] = LayoutEditorViewModel.defaultDisplays,
        initialTrayApps: [AssignedApp]? = nil
    ) {
        self.draft = initialLayout
        self.savedBaseline = initialLayout
        self.selectedZoneID = initialLayout.zones.first?.id
        self.availableDisplays = displays
        let discovered = initialTrayApps ?? Self.discoverOnDemandApps()
        self.trayApps = Self.mergeTrayApps(discovered, withAssignmentsIn: initialLayout)
        syncDraftDisplayNamesWithConnected()
    }

    // MARK: - Loading / Switching layouts

    func loadLayout(_ layout: SavedLayout) {
        draft = layout
        savedBaseline = layout
        selectedZoneID = layout.zones.first?.id
        syncDraftDisplayNamesWithConnected()
        trayApps = Self.mergeTrayApps(trayApps, withAssignmentsIn: layout)
        errorBanner = nil
        statusBanner = nil
        pendingLayoutSwitchID = nil
    }

    func loadCapturedDraft(_ captured: SavedLayout) {
        draft = captured
        selectedZoneID = captured.zones.first?.id
        syncDraftDisplayNamesWithConnected()
        trayApps = Self.mergeTrayApps(trayApps, withAssignmentsIn: captured)
        errorBanner = nil
        statusBanner = "Captured \(captured.assignments.count) window(s) into an editable draft — review and Save."
    }

    func applyFilledDraft(_ layout: SavedLayout, filledCount: Int) {
        draft = layout
        selectedZoneID = layout.zones.first(where: {
            ZonePartitionEngine.assignedApp(forZone: $0.id, in: layout) == nil && !$0.isScreenBlocked
        })?.id ?? selectedZoneID
        trayApps = Self.mergeTrayApps(trayApps, withAssignmentsIn: layout)
        errorBanner = nil
        statusBanner = "Added \(filledCount) visible window(s) into empty zones — review and Save."
    }

    /// Replaces `availableDisplays` with the currently connected hardware screens (no stale/unplugged ghosts or fake mocks).
    func updateAvailableDisplays(_ connected: [DisplayReference]) {
        guard !connected.isEmpty else {
            if availableDisplays.isEmpty {
                availableDisplays = Self.defaultDisplays
            }
            return
        }
        var deduped: [DisplayReference] = []
        var seen = Set<DisplayReference>()
        for d in connected where seen.insert(d).inserted {
            deduped.append(d)
        }
        availableDisplays = deduped
        syncDraftDisplayNamesWithConnected()
    }

    /// When a monitor's localizedName changes after unplugging a sibling (e.g. "DELL P2419H (1)" -> "DELL P2419H" with the same UUID),
    /// keep the layout's DisplayReference metadata in sync without marking the editor dirty if only the OS suffix changed.
    private func syncDraftDisplayNamesWithConnected() {
        let wasClean = (draft == savedBaseline)
        for profile in SetupProfile.allCases {
            let desired = draft.resolvedTargetDisplay(for: profile)
            if let uuid = desired.displayUUID, !uuid.isEmpty,
               let liveMatch = availableDisplays.first(where: { $0.displayUUID == uuid }),
               liveMatch != desired {
                draft.setTargetDisplay(liveMatch, for: profile)
            }
        }
        if wasClean {
            savedBaseline = draft
        }
    }

    func markSaved(_ saved: SavedLayout) {
        draft = saved
        savedBaseline = saved
        errorBanner = nil
        statusBanner = "Saved '\(saved.name)' to ~/.config/coffer"
    }

    func revertUnsavedChanges() {
        draft = savedBaseline
        selectedZoneID = draft.zones.first?.id
        errorBanner = nil
        statusBanner = "Reverted unsaved changes"
    }

    // MARK: - Header & Setup Profile edits

    func updateLayoutName(_ name: String) {
        draft.name = name
        draft.updatedAt = Date()
    }

    func updateTargetDisplayForActiveProfile(_ display: DisplayReference) {
        guard draft.resolvedTargetDisplay(for: activeSetupProfile) != display else {
            return
        }
        draft.setTargetDisplay(display, for: activeSetupProfile)
        draft.updatedAt = Date()
    }

    func updateTargetDisplay(_ display: DisplayReference) {
        updateTargetDisplayForActiveProfile(display)
    }

    func updateShortcutChord(_ chord: String) {
        let trimmed = chord.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.shortcut = trimmed.isEmpty ? nil : KeyboardShortcutBinding(chord: trimmed)
        draft.updatedAt = Date()
    }

    // MARK: - Screen Blocking edits

    func toggleSelectedZoneScreenBlocked() {
        guard let id = selectedZone?.id,
              let idx = draft.zones.firstIndex(where: { $0.id == id }) else { return }
        draft.zones[idx].isScreenBlocked.toggle()
        draft.updatedAt = Date()
    }

    func setBlockOtherDisplays(_ enabled: Bool) {
        var settings = draft.effectiveScreenBlocking
        settings.blockOtherDisplays = enabled
        draft.screenBlocking = settings
        draft.updatedAt = Date()
    }

    func setWindowGapPoints(_ gap: Double) {
        draft.windowGapPoints = max(0, min(24, gap))
        draft.updatedAt = Date()
    }

    func setFocusModeBinding(_ mode: FocusModeKind) {
        var rule = draft.focusSchedule ?? FocusScheduleRule()
        rule.focusMode = mode
        if mode == .work || mode == .deepWork {
            rule.preferredSetupProfile = rule.preferredSetupProfile ?? .work
        }
        draft.focusSchedule = rule
        draft.updatedAt = Date()
    }

    func setScheduledHours(start: Int?, end: Int?) {
        var rule = draft.focusSchedule ?? FocusScheduleRule()
        rule.startHour = start
        rule.endHour = end
        draft.focusSchedule = rule
        draft.updatedAt = Date()
    }

    func setAutoShieldOnFocus(_ enabled: Bool) {
        var rule = draft.focusSchedule ?? FocusScheduleRule()
        rule.autoShieldOnFocus = enabled
        draft.focusSchedule = rule
        draft.updatedAt = Date()
    }

    // MARK: - Zone selection & editing

    func selectZone(id: String) {
        guard draft.zones.contains(where: { $0.id == id }) else { return }
        selectedZoneID = id
    }

    /// Cycles zone selection forward (`reverse == false`) or backward (`reverse == true`) in zone order.
    func selectNextZone(reverse: Bool = false) {
        let ordered = draft.zones.sorted { $0.order < $1.order }
        guard !ordered.isEmpty else { return }
        guard let currentID = selectedZone?.id,
              let currentIndex = ordered.firstIndex(where: { $0.id == currentID }) else {
            selectedZoneID = ordered.first?.id
            return
        }
        let step = reverse ? -1 : 1
        let nextIndex = (currentIndex + step + ordered.count) % ordered.count
        selectedZoneID = ordered[nextIndex].id
    }

    func updateSelectedZoneLabel(_ label: String) {
        guard let id = selectedZone?.id,
              let idx = draft.zones.firstIndex(where: { $0.id == id }) else { return }
        draft.zones[idx].label = label
        draft.updatedAt = Date()
    }

    func addZone() {
        if let createdID = ZonePartitionEngine.addZone(in: &draft, preferredZoneID: selectedZone?.id) {
            selectedZoneID = createdID
            draft.updatedAt = Date()
            errorBanner = nil
        } else {
            errorBanner = "Selected zone is already at minimum size and cannot be split further."
        }
    }

    func splitSelectedZone(axis: SplitAxis) {
        guard let zoneID = selectedZone?.id else { return }
        if let createdID = ZonePartitionEngine.splitZone(in: &draft, zoneID: zoneID, axis: axis) {
            selectedZoneID = createdID
            draft.updatedAt = Date()
            errorBanner = nil
        } else {
            errorBanner = "Zone is too small to split along that axis."
        }
    }

    func nudgeSelectedZoneEdge(_ edge: ZoneEdge, delta: Double) {
        guard let zoneID = selectedZone?.id else { return }
        if ZonePartitionEngine.nudgeEdge(in: &draft, zoneID: zoneID, edge: edge, delta: delta) {
            draft.updatedAt = Date()
            errorBanner = nil
        } else {
            errorBanner = "Cannot move \(edge.title.lowercased()) any further without shrinking a zone below minimum size."
        }
    }

    func dragInteriorDivider(isVertical: Bool, currentBoundary: Double, toNormalizedPosition newPosition: Double) {
        if ZonePartitionEngine.setInteriorBoundary(
            in: &draft,
            isVertical: isVertical,
            currentBoundary: currentBoundary,
            newPosition: newPosition
        ) {
            draft.updatedAt = Date()
            errorBanner = nil
        }
    }

    @discardableResult
    func removeZone(id zoneID: String) -> Bool {
        guard let removeIndex = draft.zones.firstIndex(where: { $0.id == zoneID }) else {
            return false
        }
        let removedZone = draft.zones[removeIndex]
        guard draft.zones.count > 1 else {
            errorBanner = "Cannot remove the only remaining zone."
            return false
        }

        let centerX = removedZone.rect.x + removedZone.rect.width * 0.5
        let centerY = removedZone.rect.y + removedZone.rect.height * 0.5
        let wasSelected = (selectedZone?.id == zoneID)

        if ZonePartitionEngine.removeZone(in: &draft, zoneID: zoneID) {
            if wasSelected || selectedZone == nil {
                if let absorber = draft.zones.first(where: { z in
                    z.rect.minX - 1e-4 <= centerX && centerX <= z.rect.maxX + 1e-4 &&
                    z.rect.minY - 1e-4 <= centerY && centerY <= z.rect.maxY + 1e-4
                }) {
                    selectedZoneID = absorber.id
                } else {
                    let fallbackIndex = min(removeIndex, max(0, draft.zones.count - 1))
                    selectedZoneID = draft.zones[fallbackIndex].id
                }
            }
            draft.updatedAt = Date()
            errorBanner = nil
            statusBanner = "Deleted '\(removedZone.label)' — expanded neighbor to keep canvas gapless"
            return true
        } else {
            errorBanner = "Could not merge '\(removedZone.label)' with adjacent zones."
            return false
        }
    }

    @discardableResult
    func removeSelectedZone() -> Bool {
        guard let zoneID = selectedZone?.id else { return false }
        return removeZone(id: zoneID)
    }

    /// Handles a Delete / Backspace (`⌫`) or Forward Delete (`⌦`) key press inside the layout editor.
    /// Ignores the key press when the user is actively editing a text field or when a modal/confirmation dialog is active,
    /// so text editing and sheets behave normally.
    @discardableResult
    func handleDeleteKeyCommand(
        isEditingTextField: Bool = false,
        isModalPresented: Bool = false
    ) -> Bool {
        guard !isEditingTextField, !isModalPresented,
              !isShowingDeleteConfirmation, !isShowingPreviewSheet,
              pendingLayoutSwitchID == nil else {
            return false
        }
        guard selectedZone != nil else {
            return false
        }
        _ = removeSelectedZone()
        return true
    }

    /// Returns `true` when `keyCode` / `charactersIgnoringModifiers` / `modifierFlags` represent a zone-delete key press
    /// (`Delete` / `Backspace` `⌫`, `Forward Delete` `⌦`, or `⌘⌫`).
    nonisolated static func isDeleteZoneKeyEvent(
        keyCode: UInt16,
        charactersIgnoringModifiers: String?,
        modifierFlags: NSEvent.ModifierFlags
    ) -> Bool {
        let relevantModifiers = modifierFlags.intersection([.command, .option, .control, .shift])
        guard relevantModifiers.isEmpty || relevantModifiers == [.command] else {
            return false
        }
        // Hardware keyCode 51 = Delete/Backspace (⌫), 117 = Forward Delete (⌦)
        if keyCode == 51 || keyCode == 117 {
            return true
        }
        guard let chars = charactersIgnoringModifiers, let scalar = chars.unicodeScalars.first else {
            return false
        }
        return scalar.value == 0x7F || scalar.value == 0x08 || scalar.value == 0xF728
    }

    func applyPreset(_ preset: LayoutPreset) {
        ZonePartitionEngine.applyPreset(preset, to: &draft)
        selectedZoneID = draft.zones.first?.id
        draft.updatedAt = Date()
        errorBanner = nil
        statusBanner = "Reset canvas to \(preset.title)"
    }

    // MARK: - App assignments (drag & non-drag)

    func assignAppToSelectedZone(_ app: AssignedApp) {
        guard let zoneID = selectedZone?.id else { return }
        assignApp(app, toZone: zoneID, advanceSelectionToNextUnassigned: true)
    }

    func assignApp(_ app: AssignedApp, toZone zoneID: String, advanceSelectionToNextUnassigned: Bool = false) {
        ZonePartitionEngine.assignApp(app, toZone: zoneID, in: &draft)
        if advanceSelectionToNextUnassigned,
           let nextUnassigned = draft.zones.first(where: { z in
               !z.isScreenBlocked && ZonePartitionEngine.assignedApp(forZone: z.id, in: draft) == nil
           }) {
            selectedZoneID = nextUnassigned.id
        } else {
            selectedZoneID = zoneID
        }
        trayApps = Self.mergeTrayApps(trayApps, withAssignmentsIn: draft)
        draft.updatedAt = Date()
        errorBanner = nil
    }

    func keepDropLoadAlive(_ progress: Progress?) {
        dropLoad = progress
    }

    func handleDroppedBundleIdentifier(_ bundleIdentifier: String, onZone zoneID: String) -> Bool {
        let trimmed = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        // If the dropped app was already assigned to another zone and `zoneID` also holds an app, swap them cleanly!
        if let sourceZone = ZonePartitionEngine.assignedZone(forApp: trimmed, in: draft),
           sourceZone.id != zoneID,
           ZonePartitionEngine.assignedApp(forZone: zoneID, in: draft) != nil {
            ZonePartitionEngine.swapAssignments(firstZoneID: sourceZone.id, secondZoneID: zoneID, in: &draft)
            selectedZoneID = zoneID
            draft.updatedAt = Date()
            statusBanner = "Swapped apps between '\(sourceZone.label)' and '\(draft.zones.first(where: { $0.id == zoneID })?.label ?? zoneID)'"
            errorBanner = nil
            return true
        }

        let app = trayApps.first(where: { $0.bundleIdentifier.caseInsensitiveCompare(trimmed) == .orderedSame })
            ?? AssignedApp(bundleIdentifier: trimmed, displayName: trimmed)
        assignApp(app, toZone: zoneID)
        return true
    }

    func rotateZoneAppsClockwise() {
        if ZonePartitionEngine.rotateAssignmentsClockwise(in: &draft) {
            draft.updatedAt = Date()
            statusBanner = "Rotated app assignments clockwise across zones"
            errorBanner = nil
        } else {
            errorBanner = "Assign at least one app across 2 or more zones to rotate."
        }
    }

    func clearAssignmentInSelectedZone() {
        guard let zoneID = selectedZone?.id else { return }
        ZonePartitionEngine.clearAssignment(inZone: zoneID, in: &draft)
        draft.updatedAt = Date()
    }

    func unassignApp(bundleIdentifier: String) {
        ZonePartitionEngine.unassignApp(bundleIdentifier: bundleIdentifier, in: &draft)
        draft.updatedAt = Date()
    }

    func assignedApp(forZone zoneID: String) -> AssignedApp? {
        ZonePartitionEngine.assignedApp(forZone: zoneID, in: draft)
    }

    func windowTitleHint(forZone zoneID: String) -> String? {
        ZonePartitionEngine.assignment(forZone: zoneID, in: draft)?.windowTitleHint
    }

    func updateSelectedZoneWindowTitleHint(_ hint: String) {
        guard let zoneID = selectedZone?.id else { return }
        ZonePartitionEngine.setWindowTitleHint(hint, forZone: zoneID, in: &draft)
        draft.updatedAt = Date()
    }

    func launchTarget(forZone zoneID: String) -> String? {
        ZonePartitionEngine.assignment(forZone: zoneID, in: draft)?.launchTarget
    }

    func updateSelectedZoneLaunchTarget(_ target: String) {
        guard let zoneID = selectedZone?.id else { return }
        ZonePartitionEngine.setLaunchTarget(target, forZone: zoneID, in: &draft)
        draft.updatedAt = Date()
    }

    func assignedZone(forApp bundleIdentifier: String) -> LayoutZone? {
        ZonePartitionEngine.assignedZone(forApp: bundleIdentifier, in: draft)
    }

    func refreshRunningAppsIntoTray() {
        let running = Self.discoverOnDemandApps()
        trayApps = Self.mergeTrayApps(running + trayApps, withAssignmentsIn: draft)
    }

    func addCustomAppToTray(displayName: String, bundleIdentifier: String) {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundle = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !bundle.isEmpty else { return }
        let app = AssignedApp(bundleIdentifier: bundle, displayName: name)
        if !trayApps.contains(where: { $0.bundleIdentifier.caseInsensitiveCompare(bundle) == .orderedSame }) {
            trayApps.append(app)
        }
        if let zoneID = selectedZone?.id {
            assignApp(app, toZone: zoneID)
        }
    }

    func clearTrayForEmptyStateTesting() {
        trayApps = []
    }

    // MARK: - On-demand app discovery (no timer polling)

    static func discoverOnDemandApps() -> [AssignedApp] {
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> AssignedApp? in
                guard let bundleID = app.bundleIdentifier,
                      let name = app.localizedName,
                      bundleID != Bundle.main.bundleIdentifier else {
                    return nil
                }
                return AssignedApp(bundleIdentifier: bundleID, displayName: name)
            }

        if running.isEmpty {
            return previewApps
        }
        return mergeTrayApps(running + previewApps, withAssignmentsIn: nil)
    }

    private static func mergeTrayApps(_ apps: [AssignedApp], withAssignmentsIn layout: SavedLayout?) -> [AssignedApp] {
        var seen = Set<String>()
        var result: [AssignedApp] = []
        let combined = apps + (layout?.assignments.map(\.app) ?? [])
        for app in combined {
            let key = app.bundleIdentifier.lowercased()
            if seen.insert(key).inserted {
                result.append(app)
            }
        }
        return result
    }
}
