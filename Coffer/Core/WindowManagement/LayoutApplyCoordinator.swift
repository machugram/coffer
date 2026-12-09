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
    /// Non-nil when `desiredDisplay` (or its remembered fallback / role) is connected.
    var resolvedDisplay: ConnectedDisplay?
    /// Which matching tier resolved `resolvedDisplay`, if any.
    var resolvedDisplayMatchMethod: DisplayMatchMethod? = nil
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

    /// Apps that have multiple windows AND where the user explicitly chose "Leave unmoved" (`selectedWindowID == nil`).
    var unresolvedAmbiguousApps: [AssignedApp] {
        items.compactMap { item in
            if case .ambiguous(let app, _, let selectedID, _) = item.status, selectedID == nil {
                return app
            }
            return nil
        }
    }

    /// Apps with multiple windows where Coffer pre-selected the primary window (or the user picked one) in preflight.
    var multiWindowApps: [AssignedApp] {
        items.compactMap { item in
            if case .ambiguous(let app, _, _, _) = item.status {
                return app
            }
            return nil
        }
    }

    /// True when Apply should open the review sheet instead of moving windows immediately.
    /// Note: `buildPreflightPlan` pre-fills `userSelectedFallbackDisplay` with the first connected display
    /// when `resolvedDisplay == nil`, so check `resolvedDisplay == nil` rather than `requiresDisplaySelection`.
    var needsHumanReview: Bool {
        resolvedDisplay == nil || !missingApps.isEmpty || !multiWindowApps.isEmpty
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
            parts.append("\(ambigCount) skipped")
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
    /// Sentinel value when the user explicitly selects "Leave unmoved" for a multi-window app in preflight.
    static let explicitSkipWindowID = "__coffer_skip_window__"

    /// Builds a no-side-effect preflight plan by inspecting currently connected displays and open windows on demand.
    /// For multi-window apps, pre-selects the primary/largest window by default so confirming preflight moves every assigned app
    /// unless the user explicitly chooses "Leave unmoved".
    static func buildPreflightPlan(
        for layout: SavedLayout,
        profile: SetupProfile,
        defaultSoftFocus: Bool,
        windowManager: WindowManaging,
        selectedFallbackDisplay: ConnectedDisplay? = nil,
        ambiguousSelectionsByZoneID: [String: String] = [:],
        excludingDisplayIDs: Set<String> = [],
        allowUnresolvedFallback: Bool = true
    ) -> LayoutApplyPreflightPlan {
        let connected = windowManager.connectedDisplays()
        let desired = layout.resolvedTargetDisplay(for: profile)
        let resolution = DisplayGeometry.resolveDisplayWithDetails(
            for: layout,
            profile: profile,
            connected: connected,
            excludingDisplayIDs: excludingDisplayIDs
        )
        let resolved = resolution?.display
        let resolvedMethod = resolution?.method
        let chosenFallback: ConnectedDisplay?
        if let selectedFallbackDisplay {
            chosenFallback = selectedFallbackDisplay
        } else if resolved == nil && allowUnresolvedFallback {
            chosenFallback = DisplayGeometry.preferredUnresolvedFallback(
                for: desired,
                in: connected,
                excludingDisplayIDs: excludingDisplayIDs
            )
        } else {
            chosenFallback = nil
        }
        let targetDisplay = resolved ?? chosenFallback
        let usableFrame = targetDisplay?.usableFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        let assignedBundles = Set(layout.assignments.map { $0.app.bundleIdentifier.lowercased() })
        let allWindows = assignedBundles.isEmpty
            ? []
            : windowManager.enumerateEligibleWindows(bundleIdentifiers: assignedBundles)
        let softFocus = layout.softFocus ?? defaultSoftFocus
        var claimedWindowIDs = Set<String>()

        let items: [ZonePreflightItem] = layout.zones.map { zone in
            if zone.isScreenBlocked {
                return ZonePreflightItem(zone: zone, status: .screenBlocked)
            }
            guard let assignment = ZonePartitionEngine.assignment(forZone: zone.id, in: layout) else {
                return ZonePreflightItem(zone: zone, status: .unassigned)
            }
            let app = assignment.app

            let targetFrame = DisplayGeometry.screenRect(
                for: zone.rect,
                in: usableFrame,
                gapPoints: layout.effectiveWindowGapPoints
            )
            let appWindows = allWindows.filter {
                $0.bundleIdentifier.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
            }
            let unclaimedAppWindows = appWindows.filter { !claimedWindowIDs.contains($0.id) }
            let matchingWindows = unclaimedAppWindows.isEmpty ? appWindows : unclaimedAppWindows

            // If the zone specifies a repo/window-title substring hint (e.g. "door"), narrow candidates to matching window titles first.
            if let hint = assignment.windowTitleHint?.trimmingCharacters(in: .whitespacesAndNewlines),
               !hint.isEmpty {
                let titleMatches = matchingWindows.filter {
                    $0.disambiguationLabel.localizedCaseInsensitiveContains(hint)
                }
                if titleMatches.count == 1 {
                    let chosen = titleMatches[0]
                    claimedWindowIDs.insert(chosen.id)
                    return ZonePreflightItem(
                        zone: zone,
                        status: .matched(window: chosen, targetFrame: targetFrame)
                    )
                } else if titleMatches.count > 1 {
                    let defaultPrimaryID = Self.preferredPrimaryWindow(in: titleMatches)?.id
                    let rawSelection = ambiguousSelectionsByZoneID[zone.id]
                    let resolvedSelection: String?
                    if rawSelection == explicitSkipWindowID {
                        resolvedSelection = nil
                    } else if let rawSelection, titleMatches.contains(where: { $0.id == rawSelection }) {
                        resolvedSelection = rawSelection
                    } else {
                        resolvedSelection = defaultPrimaryID
                    }
                    if let resolvedSelection {
                        claimedWindowIDs.insert(resolvedSelection)
                    }
                    return ZonePreflightItem(
                        zone: zone,
                        status: .ambiguous(
                            app: app,
                            candidates: titleMatches,
                            selectedWindowID: resolvedSelection,
                            targetFrame: targetFrame
                        )
                    )
                }
            }

            switch matchingWindows.count {
            case 0:
                return ZonePreflightItem(zone: zone, status: .missingAppOrWindow(app: app))
            case 1:
                claimedWindowIDs.insert(matchingWindows[0].id)
                return ZonePreflightItem(
                    zone: zone,
                    status: .matched(window: matchingWindows[0], targetFrame: targetFrame)
                )
            default:
                // Default to the largest non-minimized window of the app (or largest minimized window if all are minimized)
                // so applying works out of the box while still surfacing all candidates in the preflight picker.
                let defaultPrimaryID = Self.preferredPrimaryWindow(in: matchingWindows)?.id

                let rawSelection = ambiguousSelectionsByZoneID[zone.id]
                let resolvedSelection: String?
                if rawSelection == explicitSkipWindowID {
                    resolvedSelection = nil
                } else if let rawSelection, matchingWindows.contains(where: { $0.id == rawSelection }) {
                    resolvedSelection = rawSelection
                } else {
                    resolvedSelection = defaultPrimaryID
                }
                if let resolvedSelection {
                    claimedWindowIDs.insert(resolvedSelection)
                }

                return ZonePreflightItem(
                    zone: zone,
                    status: .ambiguous(
                        app: app,
                        candidates: matchingWindows,
                        selectedWindowID: resolvedSelection,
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
            resolvedDisplayMatchMethod: resolvedMethod,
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

        // Refresh window frames immediately before moving (scoped to assigned apps only) so undo captures exact pre-apply geometry.
        let assignedBundles = Set(plan.layout.assignments.map { $0.app.bundleIdentifier.lowercased() })
        let latestWindowsByID = Dictionary(
            windowManager.enumerateEligibleWindows(bundleIdentifiers: assignedBundles).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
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

        // Sort left-to-right, then top-to-bottom so if a left/top window clamps to its minimum size (e.g. OrbStack 600px min-width),
        // abutting right/bottom zones can automatically adjust their starting edge to prevent window overlap.
        plannedMoves.sort { a, b in
            if abs(a.targetFrame.minX - b.targetFrame.minX) > 4 {
                return a.targetFrame.minX < b.targetFrame.minX
            }
            return a.targetFrame.minY < b.targetFrame.minY
        }

        let priorStates = plannedMoves.map {
            LayoutUndoTransaction.PriorWindowState(window: $0.window, priorFrame: $0.window.frame)
        }

        var movedOutcomes: [WindowMoveOutcome] = []
        var failedOutcomes: [WindowMoveOutcome] = []
        var movedWindows: [DiscoveredWindow] = []

        // Track horizontal/vertical boundary shifts when a window lands at a different size than its zone:
        // larger (an app minimum size) would overlap its neighbor, smaller (terminals and other apps that snap
        // to a size step) would leave a gap. The neighbor's edge follows the window's actual edge either way.
        var clampedRightEdges: [(plannedMaxX: CGFloat, actualMaxX: CGFloat, minY: CGFloat, maxY: CGFloat)] = []
        var clampedBottomEdges: [(plannedMaxY: CGFloat, actualMaxY: CGFloat, minX: CGFloat, maxX: CGFloat)] = []

        let gap = CGFloat(plan.layout.effectiveWindowGapPoints)
        // A zone with no other zone beside it is the whole screen, so it gets macOS native full screen.
        let isLoneZone = plan.layout.zones.count == 1
        for move in plannedMoves {
            var adjustedTarget = move.targetFrame

            for shift in clampedRightEdges {
                let verticallyOverlaps = min(adjustedTarget.maxY, shift.maxY) - max(adjustedTarget.minY, shift.minY) > 8
                if verticallyOverlaps && abs(adjustedTarget.minX - (shift.plannedMaxX + gap)) <= 6 {
                    let oldMaxX = adjustedTarget.maxX
                    let newMinX = shift.actualMaxX + gap
                    let newWidth = max(200, oldMaxX - newMinX)
                    adjustedTarget.origin.x = newMinX
                    adjustedTarget.size.width = newWidth
                }
            }

            for shift in clampedBottomEdges {
                let horizontallyOverlaps = min(adjustedTarget.maxX, shift.maxX) - max(adjustedTarget.minX, shift.minX) > 8
                if horizontallyOverlaps && abs(adjustedTarget.minY - (shift.plannedMaxY + gap)) <= 6 {
                    let oldMaxY = adjustedTarget.maxY
                    let newMinY = shift.actualMaxY + gap
                    let newHeight = max(140, oldMaxY - newMinY)
                    adjustedTarget.origin.y = newMinY
                    adjustedTarget.size.height = newHeight
                }
            }

            let outcome = isLoneZone
                ? windowManager.enterNativeFullScreen(move.window, on: adjustedTarget)
                : windowManager.setWindowFrame(move.window, to: adjustedTarget)
            if case .moved(_, _, let actualFrame) = outcome {
                movedOutcomes.append(outcome)
                var postMoveWindow = move.window
                postMoveWindow.frame = actualFrame
                movedWindows.append(postMoveWindow)
                if abs(actualFrame.maxX - adjustedTarget.maxX) > 4 {
                    clampedRightEdges.append((
                        plannedMaxX: adjustedTarget.maxX,
                        actualMaxX: actualFrame.maxX,
                        minY: adjustedTarget.minY,
                        maxY: adjustedTarget.maxY
                    ))
                }
                if abs(actualFrame.maxY - adjustedTarget.maxY) > 4 {
                    clampedBottomEdges.append((
                        plannedMaxY: adjustedTarget.maxY,
                        actualMaxY: actualFrame.maxY,
                        minX: adjustedTarget.minX,
                        maxX: adjustedTarget.maxX
                    ))
                }
            } else {
                failedOutcomes.append(outcome)
            }
        }

        if plan.softFocusEnabled {
            for movedWindow in movedWindows {
                windowManager.raiseWindowToFront(movedWindow)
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

    /// Executes a multi-monitor spanning apply across all provided per-display layouts (or secondary screen slices),
    /// combining all moved windows across all monitors into a single atomic 1-click Undo transaction.
    static func executeSpanningLayouts(
        _ layouts: [SavedLayout],
        profile: SetupProfile,
        defaultSoftFocus: Bool,
        windowManager: WindowManaging,
        now: Date = Date()
    ) -> LayoutApplyExecutionReport {
        var allMoved: [WindowMoveOutcome] = []
        var allMissing: [AssignedApp] = []
        var allAmbiguous: [AssignedApp] = []
        var allFailed: [WindowMoveOutcome] = []
        var combinedPriorWindows: [LayoutUndoTransaction.PriorWindowState] = []
        var displayNames: [String] = []

        // Expand any `secondaryScreenSlices` on each layout into synthetic per-screen layouts.
        var expandedLayouts: [SavedLayout] = []
        for layout in layouts {
            expandedLayouts.append(layout)
            if let slices = layout.secondaryScreenSlices {
                for slice in slices {
                    var sliceLayout = layout
                    sliceLayout.id = "\(layout.id)-slice-\(slice.display.localizedName)"
                    sliceLayout.targetDisplay = slice.display
                    sliceLayout.rememberedDisplayFallback = nil
                    sliceLayout.setupDisplays = SetupDisplayTargets(
                        regularDisplay: slice.display,
                        workDisplay: slice.display
                    )
                    sliceLayout.zones = slice.zones
                    sliceLayout.assignments = slice.assignments
                    sliceLayout.secondaryScreenSlices = nil
                    expandedLayouts.append(sliceLayout)
                }
            }
        }

        var claimedDisplayIDs = Set<String>()
        for itemLayout in expandedLayouts {
            let plan = buildPreflightPlan(
                for: itemLayout,
                profile: profile,
                defaultSoftFocus: defaultSoftFocus,
                windowManager: windowManager,
                excludingDisplayIDs: claimedDisplayIDs
            )
            if let effectiveDisplay = plan.effectiveDisplay {
                claimedDisplayIDs.insert(effectiveDisplay.id)
            }
            let report = executeConfirmedPlan(plan, windowManager: windowManager, now: now)
            allMoved.append(contentsOf: report.movedOutcomes)
            allMissing.append(contentsOf: report.skippedMissingApps)
            allAmbiguous.append(contentsOf: report.skippedUnresolvedAmbiguousApps)
            allFailed.append(contentsOf: report.failedOutcomes)
            if !displayNames.contains(report.targetDisplayName) {
                displayNames.append(report.targetDisplayName)
            }
            if let undo = report.undoTransaction {
                for prior in undo.priorWindows where !combinedPriorWindows.contains(where: { $0.window.id == prior.window.id }) {
                    combinedPriorWindows.append(prior)
                }
            }
        }

        let title = layouts.count == 1 ? (layouts.first?.name ?? "Spanning Workspace") : "\(expandedLayouts.count)-Screen Workspace"
        let combinedUndo: LayoutUndoTransaction? = allMoved.isEmpty
            ? nil
            : LayoutUndoTransaction(
                layoutID: layouts.first?.id ?? "spanning",
                layoutName: title,
                appliedAt: now,
                priorWindows: combinedPriorWindows
            )

        return LayoutApplyExecutionReport(
            layoutName: title,
            targetDisplayName: displayNames.joined(separator: " + "),
            movedOutcomes: allMoved,
            skippedMissingApps: allMissing,
            skippedUnresolvedAmbiguousApps: allAmbiguous,
            failedOutcomes: allFailed,
            undoTransaction: combinedUndo
        )
    }

    /// Restores captured prior window geometry for the most recent layout application.
    static func executeUndo(
        _ transaction: LayoutUndoTransaction,
        windowManager: WindowManaging
    ) -> LayoutUndoExecutionReport {
        let undoBundles = Set(transaction.priorWindows.map { $0.window.bundleIdentifier.lowercased() })
        let currentWindows = windowManager.enumerateEligibleWindows(bundleIdentifiers: undoBundles)
        var restoredCount = 0
        var unavailableApps: [String] = []
        var failedOutcomes: [WindowMoveOutcome] = []
        var claimedWindowIDs = Set<String>()

        for prior in transaction.priorWindows {
            let candidate = currentWindows.first(where: { $0.id == prior.window.id && !claimedWindowIDs.contains($0.id) })
                ?? currentWindows.first(where: {
                    !claimedWindowIDs.contains($0.id) &&
                    $0.processIdentifier == prior.window.processIdentifier &&
                    $0.bundleIdentifier.caseInsensitiveCompare(prior.window.bundleIdentifier) == .orderedSame
                })

            guard let liveWindow = candidate else {
                unavailableApps.append(prior.window.appDisplayName)
                continue
            }
            claimedWindowIDs.insert(liveWindow.id)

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

    private static func preferredPrimaryWindow(in candidates: [DiscoveredWindow]) -> DiscoveredWindow? {
        candidates.max { a, b in
            if a.isMinimized != b.isMinimized {
                return a.isMinimized && !b.isMinimized
            }
            return (a.frame.width * a.frame.height) < (b.frame.width * b.frame.height)
        } ?? candidates.first
    }
}
