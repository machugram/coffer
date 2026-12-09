// Copyright © 2026 Rexford Machu. See LICENSE.
// The Coffer scheme does not compile this file. The CofferAgent scheme does.
import CoreGraphics
import Foundation

/// Agent-desk MCP tools.
enum CofferAgentMCPTool: String, CaseIterable, Identifiable, Sendable {
    case tetherCompanionWindow = "coffer_tether_companion_window"
    case stageTaskWorkspace = "coffer_stage_task_workspace"
    case projectToAirPlayTV = "coffer_project_to_airplay_tv"
    case listWindows = "coffer_list_windows"
    case buildScreen = "coffer_build_screen"

    var id: String { rawValue }
}

extension CofferMCPDispatcher {
    @discardableResult
    func tetherCompanionWindow(
        anchorApp: AssignedApp,
        companionApp: AssignedApp,
        companionOnRight: Bool = true,
        companionRatio: Double = 0.35
    ) -> LayoutApplyExecutionReport? {
        let clampedCompanion = min(0.70, max(0.20, (companionRatio * 100).rounded() / 100))
        let anchorRatio = 1.0 - clampedCompanion

        appState.syncConnectedDisplays()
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

    @discardableResult
    func stageTaskWorkspace(
        taskName: String,
        apps: [AssignedApp],
        onScreen screenRef: DisplayReference? = nil,
        primaryRatio: Double = 0.55
    ) -> LayoutApplyExecutionReport? {
        placeApps(taskName: taskName, apps: apps, onScreen: screenRef, primaryRatio: primaryRatio)
    }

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
        if let external = displays.first(where: {
            let lower = $0.reference.localizedName.lowercased()
            return !lower.contains("built-in") && !lower.contains("macbook")
        }) {
            return external
        }
        return displays.last
    }

    /// Writes the live window list, including Accessibility titles, for the MCP process to read.
    /// Ad-hoc shells cannot read titles: macOS returns AXError -25211 unless the caller is Coffer.
    @discardableResult
    func publishLiveWindows() -> Bool {
        appState.syncConnectedDisplays()
        let displays = appState.connectedDisplaysList
        let trusted = appState.windowManager.isAccessibilityTrusted()
        let windows = trusted ? appState.windowManager.enumerateEligibleWindows() : []
        let records: [[String: Any]] = windows.map { window in
            let screen = DisplayGeometry.display(containing: window.frame, in: displays)
            return [
                "app": window.appDisplayName,
                "title": window.windowTitle,
                "screen": screen?.reference.localizedName ?? "Off-screen",
                "screenX": Int((screen?.fullFrame.minX ?? window.frame.minX).rounded()),
                "minimized": window.isMinimized,
                "x": Int(window.frame.minX.rounded()),
                "y": Int(window.frame.minY.rounded()),
                "width": Int(window.frame.width.rounded()),
                "height": Int(window.frame.height.rounded()),
            ]
        }
        let payload: [String: Any] = [
            "accessibilityTrusted": trusted,
            "windows": records,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) else {
            return false
        }
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("coffer", isDirectory: true)
            .appendingPathComponent("live-windows.json", isDirectory: false)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }
}
