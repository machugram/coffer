import SwiftUI

/// Focused Accessibility permission status + onboarding banner.
/// Explains why Accessibility access is required before opening System Settings, and refreshes on return.
struct AccessibilityPermissionBannerView: View {
    let isTrusted: Bool
    let onPromptPermission: () -> Void
    let onOpenSettings: () -> Void
    let onRefreshStatus: () -> Void

    var body: some View {
        if isTrusted {
            EmptyView()
        } else {
            HStack(spacing: 10) {
                Image(systemName: "hand.raised.fill")
                    .foregroundStyle(.orange)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Accessibility access needed to move, resize, or capture windows")
                        .font(.caption.weight(.semibold))
                    Text("Tidy only inspects windows when you run an action. Layout editing and Screen Blocking still work while access is off.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Grant Access…") {
                    onPromptPermission()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)

                Button("System Settings") {
                    onOpenSettings()
                }
                .controlSize(.small)

                Button {
                    onRefreshStatus()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .controlSize(.small)
                .help("Check Accessibility permission status again")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.orange.opacity(0.10))
        }
    }
}
