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
        NSApp.activate(ignoringOtherApps: true)
    }
}

enum EditorWindow {
    static let id = "tidy.layoutEditor"
    /// PRD target: generous canvas-first editor surface.
    static let minWidth: CGFloat = 680
    static let minHeight: CGFloat = 580
    static let idealWidth: CGFloat = 760
    static let idealHeight: CGFloat = 640
}
