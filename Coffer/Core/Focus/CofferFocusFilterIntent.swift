import AppIntents
import Foundation

/// Bridges running `AppState` (when Coffer is open) with AppIntents Focus Filters and Shortcuts queries,
/// falling back to `~/.config/coffer` on disk if queried out-of-band.
@MainActor
final class CofferFocusFilterRuntime {
    static let shared = CofferFocusFilterRuntime()

    weak var appState: AppState?

    func currentLayouts() -> [SavedLayout] {
        if let appState {
            return appState.layouts
        }
        return (try? CofferConfigStore().loadOrBootstrap(seedStarterLayouts: false).layouts) ?? []
    }
}

struct WorkspaceEntity: AppEntity, Sendable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Workspace"
    static let defaultQuery = WorkspaceEntityQuery()

    var id: String
    var name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct WorkspaceEntityQuery: EntityStringQuery {
    func entities(for identifiers: [WorkspaceEntity.ID]) async throws -> [WorkspaceEntity] {
        let layouts = await MainActor.run { CofferFocusFilterRuntime.shared.currentLayouts() }
        let wanted = Set(identifiers)
        return layouts
            .filter { wanted.contains($0.id) }
            .map { WorkspaceEntity(id: $0.id, name: $0.name) }
    }

    func entities(matching string: String) async throws -> [WorkspaceEntity] {
        let layouts = await MainActor.run { CofferFocusFilterRuntime.shared.currentLayouts() }
        let query = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = query.isEmpty
            ? layouts
            : layouts.filter { $0.name.localizedCaseInsensitiveContains(query) }
        return filtered.map { WorkspaceEntity(id: $0.id, name: $0.name) }
    }

    func suggestedEntities() async throws -> [WorkspaceEntity] {
        let layouts = await MainActor.run { CofferFocusFilterRuntime.shared.currentLayouts() }
        return layouts.map { WorkspaceEntity(id: $0.id, name: $0.name) }
    }
}

/// Native macOS Focus Filter (`System Settings → Focus → [Focus] → Focus Filters → Coffer`).
/// Automatically applies the chosen Coffer workspace when the macOS Focus Mode turns on,
/// and clears Coffer screen shields when the Focus Mode turns off.
struct CofferFocusFilterIntent: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Set Coffer Workspace"
    static let description: IntentDescription? = IntentDescription(
        "Apply a Coffer workspace automatically when this macOS Focus Mode turns on, and clear screen shields when it turns off."
    )

    @Parameter(
        title: "Workspace",
        description: "Workspace to apply when this macOS Focus turns on."
    )
    var workspace: WorkspaceEntity?

    @Parameter(
        title: "Shield Other Screens",
        description: "Raise dark privacy/focus shields on non-target screens while this Focus Mode is active.",
        default: false
    )
    var shieldOtherDisplays: Bool

    @Parameter(
        title: "Launch Missing Apps",
        description: "Open assigned apps that are not currently running.",
        default: true
    )
    var launchMissingApps: Bool

    var displayRepresentation: DisplayRepresentation {
        let subtitle: LocalizedStringResource? = shieldOtherDisplays
            ? LocalizedStringResource(stringLiteral: "Shield screens")
            : nil

        if let workspace {
            return DisplayRepresentation(
                title: "Workspace: \(workspace.name)",
                subtitle: subtitle
            )
        }
        return DisplayRepresentation(
            title: "No Workspace Selected",
            subtitle: "Clears Coffer screen shields"
        )
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let appState = CofferFocusFilterRuntime.shared.appState {
            appState.applySystemFocusFilter(
                workspaceID: workspace?.id,
                setupProfile: nil,
                shieldOtherDisplays: shieldOtherDisplays,
                launchMissingApps: launchMissingApps
            )
        }
        return .result()
    }
}

/// Shortcuts.app action to apply any saved Coffer workspace on demand.
struct ApplyCofferWorkspaceIntent: AppIntent {
    static let title: LocalizedStringResource = "Apply Coffer Workspace"
    static let description: IntentDescription? = IntentDescription(
        "Arrange open windows according to a saved Coffer workspace."
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Workspace")
    var workspace: WorkspaceEntity

    @Parameter(title: "Launch Missing Apps", default: true)
    var launchMissingApps: Bool

    @MainActor
    func perform() async throws -> some IntentResult {
        if let appState = CofferFocusFilterRuntime.shared.appState {
            appState.applySystemFocusFilter(
                workspaceID: workspace.id,
                setupProfile: nil,
                shieldOtherDisplays: false,
                launchMissingApps: launchMissingApps
            )
        }
        return .result()
    }
}
