import AppKit
import SwiftUI

@main
struct TidyApp: App {
    @NSApplicationDelegateAdaptor(TidyAppDelegate.self) private var appDelegate
    @State private var appState = AppState()

    var body: some Scene {
        Window("Layout Editor", id: EditorWindow.id) {
            LayoutEditorView()
                .environment(appState)
                .frame(
                    minWidth: EditorWindow.minWidth,
                    idealWidth: EditorWindow.idealWidth,
                    minHeight: EditorWindow.minHeight,
                    idealHeight: EditorWindow.idealHeight
                )
                .onOpenURL { url in
                    _ = TidyURLCommandRouter.handle(url, appState: appState)
                }
        }
        .windowStyle(.automatic)
        .windowResizability(.contentSize)
        .defaultSize(width: EditorWindow.idealWidth, height: EditorWindow.idealHeight)
        .commandsRemoved()

        MenuBarExtra(ProductIdentity.displayName, systemImage: ProductIdentity.menuBarSystemImage) {
            QuickActionsPopover()
                .environment(appState)
        }
        .menuBarExtraStyle(.window)
    }
}

final class TidyAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        ProcessInfo.processInfo.disableAutomaticTermination("Tidy menu-bar agent")
        NSApp.activate(ignoringOtherApps: true)
    }
}

enum EditorWindow {
    static let id = "tidy.layoutEditor"
    /// Compact, lightweight canvas-first utility window.
    static let minWidth: CGFloat = 560
    static let minHeight: CGFloat = 420
    static let idealWidth: CGFloat = 620
    static let idealHeight: CGFloat = 470
}
