import AppKit
import SwiftUI

/// Refined compact menu bar companion:
/// - Regular / Work setup profile switcher
/// - Saved layouts with one-click Review & Apply (opens preflight in the editor window)
/// - 1-click Undo when a recent layout apply exists
/// - Visual 3×3 quick placement grid for the focused window
/// - Screen Blocking, Capture from screen, and Edit layouts
struct QuickActionsPopover: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    private let placementColumns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            setupSwitchBar

            Divider()

            layoutsSection

            if appState.canUndoLastApply, let undo = appState.lastUndoTransaction {
                Button {
                    appState.undoLastLayoutApplication()
                } label: {
                    HStack {
                        Image(systemName: "arrow.uturn.backward.circle.fill")
                            .foregroundStyle(Color.accentColor)
                        Text("Undo '\(undo.layoutName)'")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text("\(undo.priorWindows.count) win")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.accentColor.opacity(0.12))
                    )
                }
                .buttonStyle(.plain)
            }

            Divider()

            quickPlacementsGrid

            Divider()

            utilityActionsSection

            if !appState.isAccessibilityTrusted {
                Button {
                    appState.promptForAccessibilityPermission()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "hand.raised.fill")
                        Text("Grant Accessibility access…")
                            .font(.caption.weight(.semibold))
                        Spacer()
                    }
                    .foregroundStyle(.orange)
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.orange.opacity(0.12))
                    )
                }
                .buttonStyle(.plain)
            }

            if let diag = appState.configDiagnosticMessage {
                Text(diag)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            } else if let message = appState.selectedQuickActionMessage {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(12)
        .frame(width: 316)
        .onAppear {
            appState.refreshEnvironmentState()
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: ProductIdentity.menuBarSystemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)

            Text(ProductIdentity.displayName)
                .font(.headline)

            Spacer()

            HStack(spacing: 5) {
                Circle()
                    .fill(appState.isAccessibilityTrusted ? Color.green : Color.orange)
                    .frame(width: 6, height: 6)
                Text(appState.isAccessibilityTrusted ? "Ready" : "Needs Access")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var setupSwitchBar: some View {
        HStack(spacing: 8) {
            Text("Setup")
                .font(.caption.weight(.medium))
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
    }

    private var layoutsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("WORKSPACES (\(appState.activeSetupProfile.shortTitle.uppercased()))")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if appState.connectedDisplaysList.count > 1 {
                    Button("Span All Screens") {
                        appState.applyAllScreensForActiveSetup()
                        dismiss()
                    }
                    .buttonStyle(.plain)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Button("Picker…") {
                    appState.isShowingQuickPickerSheet = true
                    openEditor()
                }
                .buttonStyle(.plain)
                .font(.caption2)
                .foregroundStyle(Color.accentColor)
            }

            ForEach(appState.layouts) { layout in
                let targetScreen = layout.resolvedTargetDisplay(for: appState.activeSetupProfile)
                let isRecommended = (appState.recommendedLayout()?.id == layout.id)
                HStack(spacing: 8) {
                    Button {
                        appState.selectLayout(id: layout.id)
                        openEditor()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(layout.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                if isRecommended {
                                    Text("RECOMMENDED NOW")
                                        .font(.system(size: 8, weight: .bold))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.green.opacity(0.20)))
                                        .foregroundStyle(.green)
                                }
                            }
                            Text(
                                "\(targetScreen.localizedName) · \(layout.zones.count)z" +
                                (layout.focusSchedule?.badgeSummary.map { " · \($0)" } ?? "")
                            )
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)

                    Button("Preview") {
                        appState.selectLayout(id: layout.id, forceDiscardUnsaved: true)
                        appState.beginApplyPreflight(for: layout)
                        openEditor()
                    }
                    .controlSize(.small)

                    Button("Apply") {
                        appState.selectLayout(id: layout.id, forceDiscardUnsaved: true)
                        appState.applyLayoutImmediately(layout)
                        dismiss()
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
            }
        }
    }

    private var quickPlacementsGrid: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SNAP FOCUSED WINDOW")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: placementColumns, spacing: 6) {
                ForEach(QuickPlacement.allCases) { placement in
                    Button {
                        appState.performQuickPlacement(placement)
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: placement.systemImage)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                            Text(placement.shortLabel)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                        )
                    }
                    .buttonStyle(.plain)
                    .help(placement.title)
                }
            }
        }
    }

    private var utilityActionsSection: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    appState.toggleScreenBlocking()
                } label: {
                    Label(
                        appState.isScreenBlockingActive ? "Unblock" : "Block Screen",
                        systemImage: appState.isScreenBlockingActive ? "eye.fill" : "eye.slash.fill"
                    )
                    .font(.caption.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(appState.isScreenBlockingActive ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05))
                    )
                }
                .buttonStyle(.plain)

                Button {
                    appState.captureCurrentScreenIntoDraft()
                    openEditor()
                } label: {
                    Label("Capture", systemImage: "camera.viewfinder")
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                        )
                }
                .buttonStyle(.plain)

                Button {
                    appState.rotateActiveLayoutAndApply()
                    dismiss()
                } label: {
                    Label("Rotate", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                        )
                }
                .buttonStyle(.plain)
                .help("Rotate apps clockwise across zones in the active layout and apply")
            }

            Button {
                openEditor()
            } label: {
                HStack {
                    Label("Open Layout Editor", systemImage: "slider.horizontal.below.rectangle")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text("⌥⌘D")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                )
            }
            .buttonStyle(.plain)
            .keyboardShortcut("d", modifiers: [.option, .command])
        }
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
    case centered
    case topHalf
    case bottomHalf
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .leftHalf: return "Left half"
        case .rightHalf: return "Right half"
        case .topHalf: return "Top half"
        case .bottomHalf: return "Bottom half"
        case .topLeft: return "Top left quarter"
        case .topRight: return "Top right quarter"
        case .bottomLeft: return "Bottom left quarter"
        case .bottomRight: return "Bottom right quarter"
        case .centered: return "Centered (60%)"
        }
    }

    var shortLabel: String {
        switch self {
        case .leftHalf: return "Left ½"
        case .rightHalf: return "Right ½"
        case .topHalf: return "Top ½"
        case .bottomHalf: return "Bottom ½"
        case .topLeft: return "Top L"
        case .topRight: return "Top R"
        case .bottomLeft: return "Bot L"
        case .bottomRight: return "Bot R"
        case .centered: return "Center"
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
