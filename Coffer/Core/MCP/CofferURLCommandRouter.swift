import Foundation

/// Parses and executes `coffer://` URL commands from the CLI (`scripts/coffer`), Raycast, Alfred, Stream Deck, or git hooks.
///
/// Supported URLs:
/// - `coffer://apply?name=tria&profile=work` (or `coffer://apply/tria`)
/// - `coffer://span?profile=work`
/// - `coffer://rotate`
/// - `coffer://snap?placement=leftHalf`
/// - `coffer://shield?active=true` (or `coffer://shield` to toggle)
/// - `coffer://undo`
@MainActor
enum CofferURLCommandRouter {
    @discardableResult
    static func handle(_ url: URL, appState: AppState) -> Bool {
        guard url.scheme?.lowercased() == "coffer" else { return false }

        let command = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems ?? []

        func param(_ key: String) -> String? {
            queryItems.first(where: { $0.name.caseInsensitiveCompare(key) == .orderedSame })?.value
        }

        if let profileStr = param("profile"),
           let profile = SetupProfile(rawValue: profileStr.lowercased()) {
            appState.setActiveSetupProfile(profile)
        }

        switch command {
        case "apply":
            let pathName = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let targetName = param("name") ?? (pathName.isEmpty ? nil : pathName)
            let launchFlag = (param("launch")?.lowercased() == "true" || param("launch") == "1")
            if let targetName,
               let matched = appState.layouts.first(where: {
                   $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                       .caseInsensitiveCompare(targetName.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame ||
                   $0.id.caseInsensitiveCompare(targetName) == .orderedSame
               }) {
                appState.selectLayout(id: matched.id, forceDiscardUnsaved: true)
                _ = appState.applyLayoutImmediately(matched, launchMissingApps: launchFlag)
                return true
            }
            _ = appState.applyLayoutImmediately(launchMissingApps: launchFlag)
            return true

        case "span":
            _ = appState.applyAllScreensForActiveSetup()
            return true

        case "rotate":
            _ = appState.rotateActiveLayoutAndApply()
            return true

        case "snap":
            if let raw = param("placement") ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).nilIfEmpty,
               let placement = QuickPlacement(rawValue: raw) {
                _ = appState.performQuickPlacement(placement)
                return true
            }
            return false

        case "shield":
            if let activeStr = param("active")?.lowercased() {
                if activeStr == "true" || activeStr == "1" {
                    appState.activateScreenBlocking()
                } else {
                    appState.deactivateScreenBlocking()
                }
            } else {
                appState.toggleScreenBlocking()
            }
            return true

        case "focus":
            let rawMode = param("mode") ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let mode = FocusModeKind(rawValue: rawMode.lowercased()) ?? .none
            let autoApply: Bool = {
                guard let applyParam = param("apply")?.lowercased() else { return true }
                return applyParam == "true" || applyParam == "1"
            }()
            _ = appState.activateFocusMode(mode, autoApply: autoApply)
            return true

        case "undo":
            _ = appState.undoLastLayoutApplication()
            return true

        case "mcp":
            let action = (param("tool") ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
            let dispatcher = CofferMCPDispatcher(appState: appState)
            switch action {
            case "tether", "coffer_tether_companion_window":
                let anchorBundle = param("anchor") ?? "com.todesktop.230313mzl4w4u92"
                let anchorName = param("anchorName") ?? anchorBundle
                let companionBundle = param("companion") ?? "com.apple.Safari"
                let companionName = param("companionName") ?? companionBundle
                let ratio = param("ratio").flatMap(Double.init) ?? 0.35
                let onRight = (param("right")?.lowercased() != "false")
                _ = dispatcher.tetherCompanionWindow(
                    anchorApp: AssignedApp(bundleIdentifier: anchorBundle, displayName: anchorName),
                    companionApp: AssignedApp(bundleIdentifier: companionBundle, displayName: companionName),
                    companionOnRight: onRight,
                    companionRatio: ratio
                )
                return true

            case "stage", "coffer_stage_task_workspace":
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
                _ = dispatcher.stageTaskWorkspace(
                    taskName: taskName,
                    apps: apps,
                    onScreen: screenRef,
                    primaryRatio: ratio
                )
                return true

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

            case "snapshot", "coffer_snapshot_and_codify":
                let name = param("name") ?? "Agent Snapshot"
                return dispatcher.snapshotAndCodify(name: name) != nil

            case "diagnose", "coffer_diagnose_layout_fit":
                let target = param("name").flatMap { name in
                    appState.layouts.first { $0.name.caseInsensitiveCompare(name) == .orderedSame || $0.id.caseInsensitiveCompare(name) == .orderedSame }
                }
                let diagnosis = dispatcher.diagnoseLayoutFit(for: target)
                appState.noteQuickAction(
                    diagnosis.issues.isEmpty
                        ? "Fit OK on \(diagnosis.targetScreenName) (gapless valid: \(diagnosis.isGaplessValid))"
                        : "\(diagnosis.issues.count) min-width clamp issue(s) on \(diagnosis.targetScreenName)"
                )
                return true

            case "restore", "coffer_restore_checkpoint":
                _ = dispatcher.restoreCheckpoint()
                return true

            default:
                return false
            }

        default:
            return false
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
