#if !COFFER_AGENT
import Foundation

/// Window-manager build. `CofferAgentRoutes.swift` replaces this type in the CofferAgent scheme.
@MainActor
enum CofferAgentRoutes {
    static func handle(
        action: String,
        appState: AppState,
        param: (String) -> String?
    ) -> Bool {
        _ = action
        _ = appState
        _ = param
        return false
    }
}
#endif
