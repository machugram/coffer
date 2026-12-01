import AppKit
import SwiftUI

/// Hosts the layout editor in a panel that hangs under the menu bar icon.
///
/// A MenuBarExtra popover closes when it loses key status, which also happens when a drag
/// session starts or when applying a layout activates other apps. This panel stays up until
/// the user closes it or clicks outside the app.
@MainActor
final class EditorPanelController {
    static let shared = EditorPanelController()

    static let width: CGFloat = 620
    static let height: CGFloat = 470

    private var panel: EditorPanel?
    private var outsideClickMonitor: Any?

    var isShowing: Bool { panel?.isVisible == true }

    func show(appState: AppState) {
        let panel = panel ?? makePanel(appState: appState)
        self.panel = panel
        panel.setFrame(frame(for: panel), display: false)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        installOutsideClickMonitor(appState: appState)
    }

    func hide() {
        panel?.orderOut(nil)
        removeOutsideClickMonitor()
    }

    private func makePanel(appState: AppState) -> EditorPanel {
        let panel = EditorPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.height + Self.barHeight),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(
            rootView: EditorPanelContent().environment(appState)
        )
        return panel
    }

    private static let barHeight: CGFloat = 29

    /// Centered under the status item, kept on screen. Falls back to the top right of the main screen.
    private func frame(for panel: NSPanel) -> NSRect {
        let size = panel.frame.size
        let anchor = MenuBarExtraOpener.statusItemScreenFrame()
        let screen = NSScreen.screens.first { anchor.map($0.frame.contains) ?? false } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = (anchor?.midX ?? visible.maxX - size.width / 2 - 12) - size.width / 2
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        let top = visible.maxY - 4
        return NSRect(x: x, y: top - size.height, width: size.width, height: size.height)
    }

    private func installOutsideClickMonitor(appState: AppState) {
        removeOutsideClickMonitor()
        // Global monitors only see events delivered to other apps, so drags inside the panel never hit this.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isShowing, !(self.panel?.attachedSheet != nil) else { return }
                appState.closeEditor()
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }
}

final class EditorPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct EditorPanelContent: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    appState.closeEditor()
                } label: {
                    Label("Close", systemImage: "xmark")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            Divider()
            LayoutEditorView()
                .frame(width: EditorPanelController.width, height: EditorPanelController.height)
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )
    }
}
