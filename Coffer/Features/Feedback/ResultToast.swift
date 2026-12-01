import AppKit
import SwiftUI

/// A small floating confirmation for actions that start outside Coffer: a global shortcut,
/// a `coffer://` command, an MCP tool. Without it the result only shows inside the editor
/// or the menu-bar popover, which the person is not looking at.
@MainActor
final class ResultToastController {
    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?

    func show(
        _ message: String,
        isError: Bool,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        dismissTask?.cancel()

        let view = ResultToastView(message: message, isError: isError, actionTitle: actionTitle) { [weak self] in
            action?()
            self?.hide()
        }
        let host = NSHostingView(rootView: view)
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize

        let panel = self.panel ?? Self.makePanel()
        self.panel = panel
        panel.contentView = host
        panel.setContentSize(size)
        panel.setFrameOrigin(Self.origin(for: size))
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        // VoiceOver does not see a panel that never takes focus, so announce it.
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ]
        )

        let seconds: Double = actionTitle == nil ? 4 : 7
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        dismissTask?.cancel()
        dismissTask = nil
        panel?.orderOut(nil)
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        return panel
    }

    private static func origin(for size: CGSize) -> CGPoint {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        return CGPoint(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 16)
    }
}

private struct ResultToastView: View {
    let message: String
    let isError: Bool
    let actionTitle: String?
    let onAction: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? Color.orange : Color.green)
                .accessibilityHidden(true)
            Text(message)
                .font(.callout)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle {
                Button(actionTitle, action: onAction)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 460)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12))
        )
        .padding(8)
        .accessibilityElement(children: .contain)
    }
}
