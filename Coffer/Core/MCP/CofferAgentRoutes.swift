// Copyright © 2026 Rexford Machu. See LICENSE.
// The Coffer scheme does not compile this file. The CofferAgent scheme does.
import Foundation

/// Agent desk `coffer://mcp/...` routes: tether, stage, AirPlay, and titled window list.
@MainActor
enum CofferAgentRoutes {
    static func handle(
        action: String,
        appState: AppState,
        param: (String) -> String?
    ) -> Bool {
        let dispatcher = CofferMCPDispatcher(appState: appState)
        switch action {
        case "tether", "coffer_tether_companion_window":
            let anchorBundle = param("anchor") ?? "com.todesktop.230313mzl4w4u92"
            let anchorName = param("anchorName") ?? anchorBundle
            let companionBundle = param("companion") ?? "com.apple.Safari"
            let companionName = param("companionName") ?? companionBundle
            let ratio = param("ratio").flatMap(Double.init) ?? 0.35
            let onRight = (param("right")?.lowercased() != "false")
            return dispatcher.tetherCompanionWindow(
                anchorApp: AssignedApp(bundleIdentifier: anchorBundle, displayName: anchorName),
                companionApp: AssignedApp(bundleIdentifier: companionBundle, displayName: companionName),
                companionOnRight: onRight,
                companionRatio: ratio
            ) != nil

        case "stage", "coffer_stage_task_workspace":
            appState.syncConnectedDisplays()
            let taskName = param("name") ?? "Agent Task"
            let rawApps = param("apps") ?? ""
            let apps = rawApps
                .split(separator: ",")
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .map { AssignedApp(bundleIdentifier: $0, displayName: $0) }
            let ratio = param("ratio").flatMap(Double.init) ?? 0.55
            let screenRef = param("screen").flatMap { screenQuery in
                dispatcher.resolveAirPlayOrExternalDisplay(
                    preferredName: screenQuery,
                    in: appState.connectedDisplaysList
                )?.reference
            }
            return dispatcher.stageTaskWorkspace(
                taskName: taskName,
                apps: apps,
                onScreen: screenRef,
                primaryRatio: ratio
            ) != nil

        case "airplay", "tv", "coffer_project_to_airplay_tv":
            let taskName = param("name") ?? "AirPlay TV Workspace"
            let rawApps = param("apps") ?? ""
            let apps = rawApps
                .split(separator: ",")
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .map { AssignedApp(bundleIdentifier: $0, displayName: $0) }
            let ratio = param("ratio").flatMap(Double.init) ?? 0.50
            let targetScreenName = param("screen")
            return dispatcher.projectToAirPlayTV(
                apps: apps,
                taskName: taskName,
                primaryRatio: ratio,
                preferredDisplayName: targetScreenName
            ) != nil

        case "windows", "coffer_list_windows":
            return dispatcher.publishLiveWindows()

        default:
            return false
        }
    }
}
