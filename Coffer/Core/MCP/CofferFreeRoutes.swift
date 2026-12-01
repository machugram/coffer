// Copyright © 2026 Rexford Machu. See LICENSE.
// Window-manager MCP routes. The agent desk routes live in CofferAgentRoutes.swift.
import Foundation

@MainActor
enum CofferFreeRoutes {
    static func handle(
        action: String,
        appState: AppState,
        param: (String) -> String?
    ) -> Bool {
        let dispatcher = CofferMCPDispatcher(appState: appState)
        switch action {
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
            if dispatcher.restoreCheckpoint() == nil {
                appState.noteQuickAction("Nothing to restore.")
                return false
            }
            return true

        default:
            return false
        }
    }
}
