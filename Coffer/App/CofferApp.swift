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
    let appState = AppState()

    func applicationDidFinishLaunching(_ notification: Notification) {
        ProcessInfo.processInfo.disableAutomaticTermination("Coffer menu-bar agent")
        _ = CofferCommandAuth.ensureToken()
        CofferMCPAgentInstaller.installBundledScripts()
        NSApp.activate(ignoringOtherApps: true)
        ApplicationsFolderMove.offerIfNeeded()
    }

    /// `coffer://` commands from scripts, MCP clients, and Raycast or Alfred.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            _ = CofferURLCommandRouter.handle(url, appState: appState)
        }
    }
}
