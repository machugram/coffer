import CoreGraphics
import Foundation

/// Per-zone resolution state shown in the no-side-effect apply preflight.
enum ZonePreflightStatus: Equatable, Sendable {
    case unassigned
    case screenBlocked
    case matched(window: DiscoveredWindow, targetFrame: CGRect)
    case ambiguous(app: AssignedApp, candidates: [DiscoveredWindow], selectedWindowID: String?, targetFrame: CGRect)
    case missingAppOrWindow(app: AssignedApp)
}

struct ZonePreflightItem: Equatable, Identifiable, Sendable {
    var zone: LayoutZone
    var status: ZonePreflightStatus

    var id: String { zone.id }
}

/// Complete no-side-effect apply preflight plan for a saved layout.
/// The same plan object drives the preflight UI and executes only after user confirmation.
struct LayoutApplyPreflightPlan: Equatable, Sendable {
    var layout: SavedLayout
    var profile: SetupProfile
    var desiredDisplay: DisplayReference
    /// Non-nil when `desiredDisplay` (or its remembered fallback) is connected.
    var resolvedDisplay: ConnectedDisplay?
    /// Connected displays the user can pick from if `resolvedDisplay == nil`.
    var fallbackDisplayChoices: [ConnectedDisplay]
    var userSelectedFallbackDisplay: ConnectedDisplay?
    var rememberFallbackChoice: Bool = true
    var softFocusEnabled: Bool
    var items: [ZonePreflightItem]

    var effectiveDisplay: ConnectedDisplay? {
        resolvedDisplay ?? userSelectedFallbackDisplay
    }

    var requiresDisplaySelection: Bool {
        resolvedDisplay == nil && userSelectedFallbackDisplay == nil
    }

    var plannedMoveCount: Int {
        items.reduce(0) { count, item in
            switch item.status {
            case .matched:
                return count + 1
            case .ambiguous(_, let candidates, let selectedID, _):
                return (selectedID != nil && candidates.contains(where: { $0.id == selectedID })) ? count + 1 : count
            case .unassigned, .screenBlocked, .missingAppOrWindow:
                return count
            }
        }
    }

    var missingApps: [AssignedApp] {
        items.compactMap { item in
            if case .missingAppOrWindow(let app) = item.status {
                return app
            }
            return nil
        }
    }

    var unresolvedAmbiguousApps: [AssignedApp] {
        items.compactMap { item in
            if case .ambiguous(let app, _, let selectedID, _) = item.status, selectedID == nil {
                return app
            }
            return nil
        }
    }
}

/// Captures pre-apply window geometry immediately before execution so the last layout apply can be undone.
/// Stored in memory only (no persistent history store in MVP).
struct LayoutUndoTransaction: Equatable, Sendable {
    struct PriorWindowState: Equatable, Sendable {
        var window: DiscoveredWindow
        var priorFrame: CGRect
    }

    var layoutID: String
    var layoutName: String
    var appliedAt: Date
    var priorWindows: [PriorWindowState]
}

struct LayoutApplyExecutionReport: Equatable, Sendable {
    var layoutName: String
    var targetDisplayName: String
    var movedOutcomes: [WindowMoveOutcome]
    var skippedMissingApps: [AssignedApp]
    var skippedUnresolvedAmbiguousApps: [AssignedApp]
    var failedOutcomes: [WindowMoveOutcome]
    var undoTransaction: LayoutUndoTransaction?

    var summaryBanner: String {
        let movedCount = movedOutcomes.count
        let failedCount = failedOutcomes.count
        let missingCount = skippedMissingApps.count
        let ambigCount = skippedUnresolvedAmbiguousApps.count

        var parts: [String] = ["Applied '\(layoutName)' on \(targetDisplayName): \(movedCount) moved"]
        if missingCount > 0 {
            parts.append("\(missingCount) not open")
        }
        if ambigCount > 0 {
            parts.append("\(ambigCount) ambiguous skipped")
        }
        if failedCount > 0 {
            parts.append("\(failedCount) failed")
        }
        return parts.joined(separator: " · ")
    }
}

struct LayoutUndoExecutionReport: Equatable, Sendable {
    var layoutName: String
    var restoredCount: Int
    var unavailableWindowApps: [String]
    var failedOutcomes: [WindowMoveOutcome]

    var summaryBanner: String {
        var parts = ["Undid '\(layoutName)': restored \(restoredCount) window(s)"]
        if !unavailableWindowApps.isEmpty {
            parts.append("\(unavailableWindowApps.count) closed/unavailable")
        }
        if !failedOutcomes.isEmpty {
            parts.append("\(failedOutcomes.count) refused restore")
        }
        return parts.joined(separator: " · ")
    }
}

/// Builds preflight plans, executes confirmed layout moves, and performs single-step best-effort undo.
@MainActor
enum LayoutApplyCoordinator {
    /// Builds a no-side-effect preflight plan by inspecting currently connected displays and open windows on demand.
    static func buildPreflightPlan(
        for layout: SavedLayout,
        profile: SetupProfile,
        defaultSoftFocus: Bool,
        windowManager: WindowManaging,
        selectedFallbackDisplay: ConnectedDisplay? = nil,
        ambiguousSelectionsByZoneID: [String: String] = [:]
    ) -> LayoutApplyPreflightPlan {
        let connected = windowManager.connectedDisplays()
        let desired = layout.resolvedTargetDisplay(for: profile)
        let resolved = DisplayGeometry.resolveDisplay(
            for: layout,
            profile: profile,
            connected: connected
        )
        let chosenFallback = selectedFallbackDisplay ?? (resolved == nil ? connected.first : nil)
        let targetDisplay = resolved ?? chosenFallback
        let usableFrame = targetDisplay?.usableFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        let allWindows = windowManager.enumerateEligibleWindows()
        let softFocus = layout.softFocus ?? defaultSoftFocus

        let items: [ZonePreflightItem] = layout.zones.map { zone in
            if zone.isScreenBlocked {
                return ZonePreflightItem(zone: zone, status: .screenBlocked)
            }
            guard let app = ZonePartitionEngine.assignedApp(forZone: zone.id, in: layout) else {
                return ZonePreflightItem(zone: zone, status: .unassigned)
            }

            let targetFrame = DisplayGeometry.screenRect(for: zone.rect, in: usableFrame)
            let matchingWindows = allWindows.filter {
                $0.bundleIdentifier.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
            }

            switch matchingWindows.count {
            case 0:
                return ZonePreflightItem(zone: zone, status: .missingAppOrWindow(app: app))
            case 1:
                return ZonePreflightItem(
                    zone: zone,
                    status: .matched(window: matchingWindows[0], targetFrame: targetFrame)
                )
            default:
                // PRD §8: multiple eligible windows are ambiguous — require explicit choice or leave unmoved.
                let selectedID = ambiguousSelectionsByZoneID[zone.id]
                return ZonePreflightItem(
                    zone: zone,
                    status: .ambiguous(
                        app: app,
                        candidates: matchingWindows,
                        selectedWindowID: selectedID,
                        targetFrame: targetFrame
                    )
                )
            }
        }

        return LayoutApplyPreflightPlan(
            layout: layout,
            profile: profile,
            desiredDisplay: desired,
            resolvedDisplay: resolved,
            fallbackDisplayChoices: connected,
            userSelectedFallbackDisplay: chosenFallback,
            rememberFallbackChoice: true,
            softFocusEnabled: softFocus,
            items: items
        )
    }

    /// Executes a confirmed preflight plan:
    /// 1) Captures prior geometry of every window about to move as one in-memory undo transaction
    /// 2) Applies each eligible window move one at a time, continuing past individual failures
    /// 3) Optionally brings moved windows forward (soft focus) without hiding/minimizing/quitting other apps
    static func executeConfirmedPlan(
        _ plan: LayoutApplyPreflightPlan,
        windowManager: WindowManaging,
        now: Date = Date()
    ) -> LayoutApplyExecutionReport {
        guard let effectiveDisplay = plan.effectiveDisplay else {
            return LayoutApplyExecutionReport(
                layoutName: plan.layout.name,
                targetDisplayName: plan.desiredDisplay.localizedName,
                movedOutcomes: [],
                skippedMissingApps: plan.missingApps,
                skippedUnresolvedAmbiguousApps: plan.unresolvedAmbiguousApps,
                failedOutcomes: [.displayUnavailable(plan.desiredDisplay)],
                undoTransaction: nil
            )
        }

        // Refresh window frames immediately before moving so undo captures exact pre-apply geometry.
        let latestWindowsByID = Dictionary(
            uniqueKeysWithValues: windowManager.enumerateEligibleWindows().map { ($0.id, $0) }
        )

        var plannedMoves: [(window: DiscoveredWindow, targetFrame: CGRect)] = []
        for item in plan.items {
            switch item.status {
            case .matched(let window, let rect):
                let fresh = latestWindowsByID[window.id] ?? window
                plannedMoves.append((fresh, rect))
            case .ambiguous(_, let candidates, let selectedID, let rect):
                if let selectedID,
                   let chosen = candidates.first(where: { $0.id == selectedID }) {
                    let fresh = latestWindowsByID[chosen.id] ?? chosen
                    plannedMoves.append((fresh, rect))
                }
            case .unassigned, .screenBlocked, .missingAppOrWindow:
                break
            }
        }

        let priorStates = plannedMoves.map {
            LayoutUndoTransaction.PriorWindowState(window: $0.window, priorFrame: $0.window.frame)
        }

        var movedOutcomes: [WindowMoveOutcome] = []
        var failedOutcomes: [WindowMoveOutcome] = []
        var movedPIDs: [pid_t] = []

        for move in plannedMoves {
            let outcome = windowManager.setWindowFrame(move.window, to: move.targetFrame)
            if outcome.isSuccess {
                movedOutcomes.append(outcome)
                if !movedPIDs.contains(move.window.processIdentifier) {
                    movedPIDs.append(move.window.processIdentifier)
                }
            } else {
                failedOutcomes.append(outcome)
            }
        }

        if plan.softFocusEnabled {
            for pid in movedPIDs {
                windowManager.bringApplicationToFront(processIdentifier: pid)
            }
        }

        let undo: LayoutUndoTransaction? = movedOutcomes.isEmpty
            ? nil
            : LayoutUndoTransaction(
                layoutID: plan.layout.id,
                layoutName: plan.layout.name,
                appliedAt: now,
                priorWindows: priorStates
            )

        return LayoutApplyExecutionReport(
            layoutName: plan.layout.name,
            targetDisplayName: effectiveDisplay.reference.localizedName,
            movedOutcomes: movedOutcomes,
            skippedMissingApps: plan.missingApps,
            skippedUnresolvedAmbiguousApps: plan.unresolvedAmbiguousApps,
            failedOutcomes: failedOutcomes,
            undoTransaction: undo
        )
    }

    /// Restores captured prior window geometry for the most recent layout application.
    static func executeUndo(
        _ transaction: LayoutUndoTransaction,
        windowManager: WindowManaging
    ) -> LayoutUndoExecutionReport {
        let currentWindows = windowManager.enumerateEligibleWindows()
        var restoredCount = 0
        var unavailableApps: [String] = []
        var failedOutcomes: [WindowMoveOutcome] = []

        for prior in transaction.priorWindows {
            // Match by exact window ID first, or fall back to single window of the same PID/bundleID.
            let candidate = currentWindows.first(where: { $0.id == prior.window.id })
                ?? currentWindows.first(where: {
                    $0.processIdentifier == prior.window.processIdentifier &&
                    $0.bundleIdentifier.caseInsensitiveCompare(prior.window.bundleIdentifier) == .orderedSame
                })

            guard let liveWindow = candidate else {
                unavailableApps.append(prior.window.appDisplayName)
                continue
            }

            let outcome = windowManager.setWindowFrame(liveWindow, to: prior.priorFrame)
            if outcome.isSuccess {
                restoredCount += 1
            } else {
                failedOutcomes.append(outcome)
            }
        }

        return LayoutUndoExecutionReport(
            layoutName: transaction.layoutName,
            restoredCount: restoredCount,
            unavailableWindowApps: unavailableApps,
            failedOutcomes: failedOutcomes
        )
    }
}
