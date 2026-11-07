import CoreGraphics
import Foundation

/// High-leverage Model Context Protocol (MCP) tool definitions and execution router for Coffer.
/// Designed around how AI coding agents (Cursor, Claude Code, Windsurf) actually work:
/// spatial topology inspection, intent-based task staging, companion window tethering,
/// min-width constraint diagnosis, focus/recording shields, and checkpoint restoration.
enum CofferMCPTool: String, CaseIterable, Identifiable, Sendable {
    case inspectDesktopTopology = "coffer_inspect_desktop_topology"
    case stageTaskWorkspace = "coffer_stage_task_workspace"
    case tetherCompanionWindow = "coffer_tether_companion_window"
    case projectToAirPlayTV = "coffer_project_to_airplay_tv"
    case diagnoseLayoutFit = "coffer_diagnose_layout_fit"
    case startFocusSession = "coffer_focus_session"
    case snapshotAndCodify = "coffer_snapshot_and_codify"
    case restoreCheckpoint = "coffer_restore_checkpoint"

    var id: String { rawValue }

    var summary: String {
        switch self {
        case .inspectDesktopTopology:
            return "Returns the live multi-monitor physical map (left-to-right order, UUIDs, resolutions, AirPlay/wireless flags, Regular/Work profile) plus every open or minimized app window and which screen it occupies."
        case .stageTaskWorkspace:
            return "Stages a task-specific multi-app workspace (e.g. 'ios-debug', 'web-dev', 'code-review') on a target screen without requiring the LLM to compute coordinates; unminimizes Dock windows and returns a checkpoint token."
        case .tetherCompanionWindow:
            return "Docks a companion app (Simulator, Safari, Terminal) beside the user's active anchor app (e.g. Cursor) on the same monitor at a chosen split ratio (e.g. 65% / 35%)."
        case .projectToAirPlayTV:
            return "Stages 1–4 apps (dashboards, browser previews, Simulator, logs, or slides) directly onto an AirPlay TV, Apple TV, or wireless Sidecar display in a gapless layout while leaving your primary Mac coding screen untouched."
        case .diagnoseLayoutFit:
            return "Checks assigned apps against the target monitor's pixel dimensions, detecting min-width clamping (e.g. OrbStack 600px vs 480px zone) and returning auto-reflowed gapless splits."
        case .startFocusSession:
            return "Stages only the specified apps for a screen-share, demo recording, or deep-work session and raises non-destructive Screen Blocking shields on secondary monitors or unused zones."
        case .snapshotAndCodify:
            return "Captures the live window arrangement on a monitor, snaps frames into a validated gapless partition, binds it to Regular or Work setup by hardware UUID, and writes ~/.config/coffer/layouts/<id>.json."
        case .restoreCheckpoint:
            return "Restores the exact pre-task window frames across monitors after an agent finishes a debugging, browser-use, AirPlay TV projection, or demo task."
        }
    }
}

/// Structured report returned by `coffer_inspect_desktop_topology`.
struct DesktopTopologyReport: Codable, Equatable, Sendable {
    struct ScreenNode: Codable, Equatable, Sendable {
        var orderLeftToRight: Int
        var localizedName: String
        var displayUUID: String?
        var pixelWidth: Int
        var pixelHeight: Int
        var originX: Int
        var originY: Int
        var isAirPlayOrWireless: Bool = false
        var visibleApps: [String]
    }

    var activeSetupProfile: SetupProfile
    var isScreenBlockingActive: Bool
    var canRestoreCheckpoint: Bool
    var screens: [ScreenNode]
    var minimizedAppsInDock: [String]
    var savedWorkspaces: [String]
}

/// Structured diagnosis returned by `coffer_diagnose_layout_fit`.
struct LayoutFitDiagnosis: Codable, Equatable, Sendable {
    struct ZoneFitIssue: Codable, Equatable, Sendable {
        var zoneID: String
        var zoneLabel: String
        var appName: String
        var plannedWidthPx: Int
        var actualClampedWidthPx: Int
        var recommendedNormalizedWidth: Double
    }

    var layoutName: String
    var targetScreenName: String
    var isGaplessValid: Bool
    var issues: [ZoneFitIssue]
}

@MainActor
final class CofferMCPDispatcher {
    private unowned let appState: AppState

    init(appState: AppState) {
        self.appState = appState
    }

    // MARK: - 1. coffer_inspect_desktop_topology

    func inspectDesktopTopology() -> DesktopTopologyReport {
        appState.syncConnectedDisplays()
        let displays = appState.connectedDisplaysList
        let windows = appState.windowManager.enumerateEligibleWindows()

        let screenNodes: [DesktopTopologyReport.ScreenNode] = displays.enumerated().map { idx, display in
            let appsOnScreen = windows
                .filter { !$0.isMinimized && DisplayGeometry.display(containing: $0.frame, in: displays)?.id == display.id }
                .map(\.appDisplayName)
            let uniqueApps = Array(NSOrderedSet(array: appsOnScreen)) as? [String] ?? appsOnScreen

            return DesktopTopologyReport.ScreenNode(
                orderLeftToRight: idx + 1,
                localizedName: display.reference.localizedName,
                displayUUID: display.reference.displayUUID,
                pixelWidth: display.reference.pixelWidth,
                pixelHeight: display.reference.pixelHeight,
                originX: Int(display.fullFrame.minX),
                originY: Int(display.fullFrame.minY),
                isAirPlayOrWireless: display.reference.isAirPlayOrWireless,
                visibleApps: uniqueApps
            )
        }

        let minimized = windows.filter(\.isMinimized).map(\.appDisplayName)

        return DesktopTopologyReport(
            activeSetupProfile: appState.activeSetupProfile,
            isScreenBlockingActive: appState.isScreenBlockingActive,
            canRestoreCheckpoint: appState.canUndoLastApply,
            screens: screenNodes,
            minimizedAppsInDock: minimized,
            savedWorkspaces: appState.layouts.map(\.name)
        )
    }

    // MARK: - 2. coffer_tether_companion_window

    /// Docks `companionApp` beside `anchorApp` on whichever screen `anchorApp` currently occupies.
    @discardableResult
    func tetherCompanionWindow(
        anchorApp: AssignedApp,
        companionApp: AssignedApp,
        companionOnRight: Bool = true,
        companionRatio: Double = 0.35
    ) -> LayoutApplyExecutionReport? {
        let clampedCompanion = min(0.70, max(0.20, (companionRatio * 100).rounded() / 100))
        let anchorRatio = 1.0 - clampedCompanion

        let windows = appState.windowManager.enumerateEligibleWindows(
            bundleIdentifiers: [anchorApp.bundleIdentifier, companionApp.bundleIdentifier]
        )
        let displays = appState.connectedDisplaysList
        let anchorWindow = windows.first {
            $0.bundleIdentifier.caseInsensitiveCompare(anchorApp.bundleIdentifier) == .orderedSame
        }
        let targetDisplay = anchorWindow.flatMap { DisplayGeometry.display(containing: $0.frame, in: displays) }
            ?? displays.first

        guard let screen = targetDisplay else { return nil }

        let leftZoneRect = NormalizedRect(
            x: 0,
            y: 0,
            width: companionOnRight ? anchorRatio : clampedCompanion,
            height: 1.0
        )
        let rightZoneRect = NormalizedRect(
            x: leftZoneRect.width,
            y: 0,
            width: 1.0 - leftZoneRect.width,
            height: 1.0
        )

        let leftApp = companionOnRight ? anchorApp : companionApp
        let rightApp = companionOnRight ? companionApp : anchorApp

        let ephemeralLayout = SavedLayout(
            id: "mcp-tether-\(UUID().uuidString.lowercased())",
            name: "\(anchorApp.displayName) + \(companionApp.displayName)",
            targetDisplay: screen.reference,
            zones: [
                LayoutZone(id: "zone-left", label: leftApp.displayName, order: 0, rect: leftZoneRect),
                LayoutZone(id: "zone-right", label: rightApp.displayName, order: 1, rect: rightZoneRect),
            ],
            assignments: [
                AppAssignment(zoneID: "zone-left", app: leftApp),
                AppAssignment(zoneID: "zone-right", app: rightApp),
            ],
            createdAt: Date(),
            updatedAt: Date()
        )

        return appState.applyLayoutImmediately(ephemeralLayout)
    }

    // MARK: - 3. coffer_stage_task_workspace

    /// Stages 1–8 apps into an optimal gapless partition for an agent task without requiring coordinate math from the LLM.
    @discardableResult
    func stageTaskWorkspace(
        taskName: String,
        apps: [AssignedApp],
        onScreen screenRef: DisplayReference? = nil,
        primaryRatio: Double = 0.55
    ) -> LayoutApplyExecutionReport? {
        let cappedApps = Array(apps.prefix(ScreenArrangementCapture.captureCeiling))
        guard !cappedApps.isEmpty else { return nil }

        let targetScreen = screenRef ?? appState.editor.currentSetupDisplay
        let primaryW = min(0.75, max(0.35, (primaryRatio * 100).rounded() / 100))
        let secondaryW = 1.0 - primaryW

        let zones: [LayoutZone]
        switch cappedApps.count {
        case 1:
            zones = [LayoutZone(id: "zone-1", label: cappedApps[0].displayName, order: 0, rect: .fullScreen)]
        case 2:
            zones = [
                LayoutZone(id: "zone-1", label: cappedApps[0].displayName, order: 0, rect: NormalizedRect(x: 0, y: 0, width: primaryW, height: 1)),
                LayoutZone(id: "zone-2", label: cappedApps[1].displayName, order: 1, rect: NormalizedRect(x: primaryW, y: 0, width: secondaryW, height: 1)),
            ]
        case 3:
            zones = [
                LayoutZone(id: "zone-1", label: cappedApps[0].displayName, order: 0, rect: NormalizedRect(x: 0, y: 0, width: primaryW, height: 1)),
                LayoutZone(id: "zone-2", label: cappedApps[1].displayName, order: 1, rect: NormalizedRect(x: primaryW, y: 0, width: secondaryW, height: 0.5)),
                LayoutZone(id: "zone-3", label: cappedApps[2].displayName, order: 2, rect: NormalizedRect(x: primaryW, y: 0.5, width: secondaryW, height: 0.5)),
            ]
        default:
            zones = ScreenArrangementCapture.makeGaplessZones(
                forCount: cappedApps.count,
                labels: cappedApps.map(\.displayName)
            )
        }

        let assignments = zip(zones, cappedApps).map { zone, app in
            AppAssignment(zoneID: zone.id, app: app)
        }

        let stagedLayout = SavedLayout(
            id: "mcp-stage-\(UUID().uuidString.lowercased())",
            name: taskName,
            targetDisplay: targetScreen,
            zones: zones,
            assignments: assignments,
            createdAt: Date(),
            updatedAt: Date()
        )

        return appState.applyLayoutImmediately(stagedLayout)
    }

    // MARK: - 3b. coffer_project_to_airplay_tv

    /// Resolves a connected AirPlay / Apple TV / wireless display (or a screen matching `preferredDisplayName`),
    /// stages 1–4 apps onto that TV in a validated gapless layout (unminimizing from the Dock if needed),
    /// and leaves the primary Mac coding screen untouched with a single-call Undo checkpoint.
    @discardableResult
    func projectToAirPlayTV(
        apps: [AssignedApp],
        taskName: String = "AirPlay TV Workspace",
        primaryRatio: Double = 0.50,
        preferredDisplayName: String? = nil
    ) -> LayoutApplyExecutionReport? {
        appState.syncConnectedDisplays()
        let displays = appState.connectedDisplaysList
        guard let tvDisplay = resolveAirPlayOrExternalDisplay(preferredName: preferredDisplayName, in: displays) else {
            return nil
        }
        return stageTaskWorkspace(
            taskName: taskName,
            apps: apps,
            onScreen: tvDisplay.reference,
            primaryRatio: primaryRatio
        )
    }

    /// Resolves a connected AirPlay/TV display first, or matches by name substring, or falls back to a secondary display.
    func resolveAirPlayOrExternalDisplay(
        preferredName: String? = nil,
        in displays: [ConnectedDisplay]
    ) -> ConnectedDisplay? {
        guard !displays.isEmpty else { return nil }
        if let query = preferredName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !query.isEmpty,
           query.caseInsensitiveCompare("airplay") != .orderedSame,
           query.caseInsensitiveCompare("tv") != .orderedSame {
            if let byName = displays.first(where: {
                $0.reference.localizedName.localizedCaseInsensitiveContains(query) ||
                ($0.reference.displayUUID?.localizedCaseInsensitiveContains(query) == true)
            }) {
                return byName
            }
        }
        if let wireless = displays.first(where: \.reference.isAirPlayOrWireless) {
            return wireless
        }
        // If multiple screens exist, pick the non-built-in external screen.
        if let external = displays.first(where: {
            let lower = $0.reference.localizedName.lowercased()
            return !lower.contains("built-in") && !lower.contains("macbook")
        }) {
            return external
        }
        return displays.last
    }

    // MARK: - 4. coffer_focus_session

    /// Stages only `keepVisibleApps` on the target display and raises Screen Blocking shields on other displays.
    @discardableResult
    func startFocusSession(
        keepVisibleApps: [AssignedApp],
        shieldOtherDisplays: Bool = true
    ) -> LayoutApplyExecutionReport? {
        let report = stageTaskWorkspace(taskName: "Focus Session", apps: keepVisibleApps)
        if shieldOtherDisplays {
            appState.editor.setBlockOtherDisplays(true)
            appState.activateScreenBlocking()
        }
        return report
    }

    // MARK: - 5. coffer_diagnose_layout_fit

    /// Default known minimum window widths (in points/pixels) for common macOS developer apps that clamp `kAXSizeAttribute`.
    static let defaultKnownMinimumWidths: [String: Int] = [
        "dev.kdrag0n.macvirt": 600,             // OrbStack
        "com.apple.dt.xcode": 640,              // Xcode
        "com.todesktop.230313mzl4w4u92": 500,   // Cursor
        "com.apple.safari": 500,                // Safari
    ]

    /// Checks assigned apps against the target monitor's usable width, detecting minimum-width clamping (e.g. OrbStack 600px in a 480px zone)
    /// and returning recommended normalized zone widths.
    func diagnoseLayoutFit(
        for layout: SavedLayout? = nil,
        profile: SetupProfile? = nil,
        knownMinWidthByBundleID: [String: Int] = [:]
    ) -> LayoutFitDiagnosis {
        let targetLayout = layout ?? appState.editor.draft
        let activeProfile = profile ?? appState.activeSetupProfile
        let connected = appState.windowManager.connectedDisplays()
        let resolvedDisplay = DisplayGeometry.resolveDisplay(
            for: targetLayout,
            profile: activeProfile,
            connected: connected
        ) ?? connected.first

        let usableWidth = max(1.0, Double(resolvedDisplay?.usableFrame.width ?? 1920))
        let screenName = resolvedDisplay?.reference.localizedName ?? targetLayout.resolvedTargetDisplay(for: activeProfile).localizedName
        let isValid = (try? LayoutValidator.validate(targetLayout)) != nil

        var mergedMinWidths = Self.defaultKnownMinimumWidths
        for (k, v) in knownMinWidthByBundleID {
            mergedMinWidths[k.lowercased()] = v
        }

        var issues: [LayoutFitDiagnosis.ZoneFitIssue] = []
        for zone in targetLayout.zones where !zone.isScreenBlocked {
            guard let assignment = ZonePartitionEngine.assignment(forZone: zone.id, in: targetLayout) else {
                continue
            }
            let bundleKey = assignment.app.bundleIdentifier.lowercased()
            let plannedPx = Int(round(zone.rect.width * usableWidth))
            if let minWidthPx = mergedMinWidths[bundleKey], minWidthPx > plannedPx {
                let recommended = min(0.85, max(ZonePartitionEngine.minimumZoneDimension, ceil((Double(minWidthPx) / usableWidth) * 100.0) / 100.0))
                issues.append(
                    LayoutFitDiagnosis.ZoneFitIssue(
                        zoneID: zone.id,
                        zoneLabel: zone.label,
                        appName: assignment.app.displayName,
                        plannedWidthPx: plannedPx,
                        actualClampedWidthPx: minWidthPx,
                        recommendedNormalizedWidth: recommended
                    )
                )
            }
        }

        return LayoutFitDiagnosis(
            layoutName: targetLayout.name,
            targetScreenName: screenName,
            isGaplessValid: isValid,
            issues: issues
        )
    }

    // MARK: - 6. coffer_snapshot_and_codify

    /// Captures the live window arrangement on the target monitor, snaps frames into a validated gapless partition,
    /// binds it to the active `SetupProfile` by hardware UUID, and writes `~/.config/coffer/layouts/<id>.json`.
    @discardableResult
    func snapshotAndCodify(
        name: String,
        profile: SetupProfile? = nil
    ) -> SavedLayout? {
        let effectiveProfile = profile ?? appState.activeSetupProfile
        let displays = appState.windowManager.connectedDisplays()
        let targetDisplay = DisplayGeometry.resolveDisplay(
            for: appState.editor.draft,
            profile: effectiveProfile,
            connected: displays
        ) ?? displays.first

        guard let display = targetDisplay else { return nil }
        let windows = appState.windowManager.enumerateEligibleWindows()
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmedName.isEmpty ? "Agent Snapshot" : trimmedName

        guard var captured = ScreenArrangementCapture.captureDraft(
            from: windows,
            on: display,
            profile: effectiveProfile,
            layoutName: finalName
        ) else {
            return nil
        }

        let slug = finalName
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        captured.id = slug.isEmpty ? UUID().uuidString.lowercased() : slug
        captured.setTargetDisplay(display.reference, for: effectiveProfile)

        guard (try? LayoutValidator.validate(captured)) != nil else { return nil }
        try? appState.saveLayout(captured)
        return captured
    }

    // MARK: - 7. coffer_restore_checkpoint

    @discardableResult
    func restoreCheckpoint() -> LayoutUndoExecutionReport? {
        if appState.isScreenBlockingActive {
            appState.deactivateScreenBlocking()
        }
        return appState.undoLastLayoutApplication()
    }
}
