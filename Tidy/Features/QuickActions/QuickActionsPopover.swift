import AppKit
import SwiftUI

/// Compact menu bar companion for quick actions, setup switching, screen blocking, and opening the editor.
struct QuickActionsPopover: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            Divider()

            setupProfileRow

            Divider().padding(.vertical, 4)

            sectionTitle("Layouts (\(appState.activeSetupProfile.shortTitle) setup)")
            if appState.layouts.isEmpty {
                placeholderRow("No saved layouts yet", systemImage: "square.dashed")
            } else {
                ForEach(appState.layouts) { layout in
                    let targetScreen = layout.resolvedTargetDisplay(for: appState.activeSetupProfile)
                    Button {
                        appState.selectLayout(id: layout.id)
                        appState.noteQuickAction(
                            "Selected '\(layout.name)' → \(targetScreen.localizedName) (full apply preflight lands in Phase 4)"
                        )
                    } label: {
                        HStack(spacing: 6) {
                            Label(layout.name, systemImage: "rectangle.3.group")
                            Spacer()
                            Text(targetScreen.localizedName)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text("\(layout.zones.count)z")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                }
            }

            Divider().padding(.vertical, 4)

            sectionTitle("Quick placements (focused window)")
            ForEach(QuickPlacement.allCases) { placement in
                Button {
                    appState.performQuickPlacement(placement)
                } label: {
                    Label(placement.title, systemImage: placement.systemImage)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }

            Divider().padding(.vertical, 4)

            Button {
                appState.toggleScreenBlocking()
            } label: {
                Label(
                    appState.isScreenBlockingActive ? "Unblock screens" : "Toggle Screen Blocking",
                    systemImage: appState.isScreenBlockingActive ? "eye.fill" : "eye.slash.fill"
                )
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)

            Button {
                appState.captureCurrentScreenIntoDraft()
                openEditor()
            } label: {
                Label("Capture from screen", systemImage: "camera.viewfinder")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)

            Button {
                openEditor()
            } label: {
                Label("Edit layouts", systemImage: "rectangle.3.group")
            }
            .buttonStyle(.plain)
            .keyboardShortcut("d", modifiers: [.option, .command])
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            if !appState.isAccessibilityTrusted {
                Divider().padding(.vertical, 4)
                Button {
                    appState.promptForAccessibilityPermission()
                } label: {
                    Label("Grant Accessibility access…", systemImage: "hand.raised.fill")
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }

            if let diag = appState.configDiagnosticMessage {
                Divider().padding(.vertical, 4)
                Text(diag)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            } else if let message = appState.selectedQuickActionMessage {
                Divider().padding(.vertical, 4)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
            }
        }
        .frame(width: 300)
        .padding(.vertical, 8)
        .onAppear {
            appState.refreshEnvironmentState()
        }
    }

    private var header: some View {
        HStack {
            Text(ProductIdentity.displayName)
                .font(.headline)
            Spacer()
            Circle()
                .fill(appState.isAccessibilityTrusted ? Color.green : Color.orange)
                .frame(width: 7, height: 7)
                .help(appState.isAccessibilityTrusted ? "Accessibility access granted" : "Accessibility access required")
            Text("⌥⌘D editor")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }

    private var setupProfileRow: some View {
        HStack(spacing: 8) {
            Text("Setup:")
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker(
                "Setup",
                selection: Binding(
                    get: { appState.activeSetupProfile },
                    set: { appState.setActiveSetupProfile($0) }
                )
            ) {
                ForEach(SetupProfile.allCases) { profile in
                    Text(profile.shortTitle).tag(profile)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 2)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 2)
    }

    private func placeholderRow(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
    }

    private func openEditor() {
        appState.openEditor()
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: EditorWindow.id)
        dismiss()
    }
}

enum QuickPlacement: String, CaseIterable, Identifiable, Sendable {
    case leftHalf
    case rightHalf
    case topHalf
    case bottomHalf
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
    case centered

    var id: String { rawValue }

    var title: String {
        switch self {
        case .leftHalf: return "Left half"
        case .rightHalf: return "Right half"
        case .topHalf: return "Top half"
        case .bottomHalf: return "Bottom half"
        case .topLeft: return "Top left"
        case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"
        case .bottomRight: return "Bottom right"
        case .centered: return "Centered (60%)"
        }
    }

    var systemImage: String {
        switch self {
        case .leftHalf: return "rectangle.lefthalf.filled"
        case .rightHalf: return "rectangle.righthalf.filled"
        case .topHalf: return "rectangle.topthird.inset.filled"
        case .bottomHalf: return "rectangle.bottomthird.inset.filled"
        case .topLeft, .topRight, .bottomLeft, .bottomRight: return "rectangle.split.2x2"
        case .centered: return "rectangle.center.inset.filled"
        }
    }
}
