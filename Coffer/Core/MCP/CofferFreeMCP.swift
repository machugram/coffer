// Copyright © 2026 Rexford Machu. See LICENSE.
// Compiled by the Coffer scheme and the CofferAgent scheme.
import CoreGraphics
import Foundation

/// MCP tools that ship with the window manager.
enum CofferMCPTool: String, CaseIterable, Identifiable, Sendable {
    case inspectDesktopTopology = "coffer_inspect_desktop_topology"
    case diagnoseLayoutFit = "coffer_diagnose_layout_fit"
    case startFocusSession = "coffer_focus_session"
    case snapshotAndCodify = "coffer_snapshot_and_codify"
    case restoreCheckpoint = "coffer_restore_checkpoint"

    var id: String { rawValue }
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
    unowned let appState: AppState

    init(appState: AppState) {
        self.appState = appState
    }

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

    /// Shared gapless placement used by the free focus tool. The stage and tether tools live in the agent desk.
    @discardableResult
    func placeApps(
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

    @discardableResult
    func startFocusSession(
        keepVisibleApps: [AssignedApp],
        shieldOtherDisplays: Bool = true
    ) -> LayoutApplyExecutionReport? {
        let report = placeApps(taskName: "Focus Session", apps: keepVisibleApps)
        if shieldOtherDisplays {
            appState.editor.setBlockOtherDisplays(true)
            appState.activateScreenBlocking()
        }
        return report
    }

    static let defaultKnownMinimumWidths: [String: Int] = [
        "dev.kdrag0n.macvirt": 600,
        "com.apple.dt.xcode": 640,
        "com.todesktop.230313mzl4w4u92": 500,
        "com.apple.safari": 500,
    ]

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
        ) ?? DisplayGeometry.mainDisplay(in: connected) ?? connected.first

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
        ) ?? DisplayGeometry.mainDisplay(in: displays) ?? displays.first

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

        do {
            try LayoutValidator.validate(captured)
            try appState.saveLayout(captured)
        } catch {
            CofferLog.commands.error("Snapshot '\(finalName, privacy: .public)' not saved: \(error.localizedDescription, privacy: .public)")
            appState.noteQuickAction("Could not save '\(finalName)': \(error.localizedDescription)")
            return nil
        }
        appState.noteQuickAction("Saved '\(finalName)' with \(captured.zones.count) zone(s).")
        return captured
    }

    @discardableResult
    func restoreCheckpoint() -> LayoutUndoExecutionReport? {
        if appState.isScreenBlockingActive {
            appState.deactivateScreenBlocking()
        }
        return appState.undoLastLayoutApplication()
    }
}
