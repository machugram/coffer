import AppIntents
import AppKit
import SwiftUI

@main
struct CofferApp: App {
    @NSApplicationDelegateAdaptor(CofferAppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra(ProductIdentity.displayName, image: ProductIdentity.menuBarImageName) {
            QuickActionsPopover()
                .environment(appDelegate.appState)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class CofferAppDelegate: NSObject, NSApplicationDelegate {
    let appState: AppState

    override init() {
        // As the unit-test host, never read or write the user's real ~/.config/coffer.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            let scratch = FileManager.default.temporaryDirectory
                .appendingPathComponent("CofferTestHost-\(UUID().uuidString)", isDirectory: true)
            self.appState = AppState(configStore: CofferConfigStore(preferredRootURL: scratch, fallbackRootURL: scratch))
        } else {
            self.appState = AppState()
        }
        super.init()
    }

    init(appState: AppState) {
        self.appState = appState
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ProcessInfo.processInfo.disableAutomaticTermination("Coffer menu-bar agent")
        CofferFocusFilterRuntime.shared.appState = appState
        _ = CofferCommandAuth.ensureToken()
        CofferMCPAgentInstaller.installBundledScripts()
        NSApp.activate(ignoringOtherApps: true)
        ApplicationsFolderMove.offerIfNeeded()
        appState.consumePendingUpdateSwapErrorIfAny()
        Task { @MainActor [appState] in
            await appState.syncCurrentSystemFocusFilterOnLaunch()
        }
        // Wait a beat so MenuBarExtra mounts its status item before anchoring the editor panel.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [appState] in
            appState.presentFirstLaunchWalkthroughIfNeeded()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [appState] in
            Task { @MainActor in
                await appState.checkForUpdatesIfDue()
            }
        }
    }

    /// Opening Coffer again (Spotlight, Finder, Launchpad, or `open -a`) while it is already running
    /// opens the editor panel — even when the menu bar icon is clipped behind a MacBook notch.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        appState.openEditor()
        return true
    }

    /// `coffer://` commands from scripts, MCP clients, and Raycast or Alfred.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            _ = CofferURLCommandRouter.handle(url, appState: appState)
        }
    }
}
