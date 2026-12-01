import SwiftUI

/// Compact single-line Accessibility permission bar.
struct AccessibilityPermissionBannerView: View {
    let isTrusted: Bool
    let onPromptPermission: () -> Void
    let onResetAndPrompt: () -> Void
    let onOpenSettings: () -> Void
    let onRefreshStatus: () -> Void

    var body: some View {
        if isTrusted {
            EmptyView()
        } else {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)

                Text("Accessibility permission required to place windows.")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)

                Spacer()

                Button("Grant…") {
                    onPromptPermission()
                }
                .controlSize(.mini)
                .buttonStyle(.borderedProminent)

                Button("Reset TCC") {
                    onResetAndPrompt()
                }
                .controlSize(.mini)
                .help("Clears stale macOS Accessibility entry after a local rebuild and re-prompts")

                Button("Settings") {
                    onOpenSettings()
                }
                .controlSize(.mini)

                Button {
                    onRefreshStatus()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
                .help("Refresh permission status")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color.orange.opacity(0.12))
        }
    }
}
