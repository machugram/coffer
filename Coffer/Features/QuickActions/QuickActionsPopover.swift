import AppKit
import SwiftUI

/// Sleek, compact menu bar companion (`276pt` wide):
/// - Combined header + Regular/Work setup toggle on a single row
/// - Compact workspace list with 1-click Apply and Preflight preview
/// - Slim 1-row quick-snap icon bar for the focused window
/// - Compact footer for Screen Blocking, Capture, Rotate, and Editor (`⌥⌘D`)
struct QuickActionsPopover: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerBar

            Divider()

            layoutsSection

            if appState.canUndoLastApply, let undo = appState.lastUndoTransaction {
                Button {
                    appState.undoLastLayoutApplication()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.uturn.backward.circle.fill")
                            .foregroundStyle(Color.accentColor)
                        Text("Undo '\(undo.layoutName)'")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text("\(undo.priorWindows.count)w")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.accentColor.opacity(0.11))
                    )
                }
                .buttonStyle(.plain)
            }

            Divider()

            quickSnapStrip

            Divider()

            footerActionsRow

            if !appState.isAccessibilityTrusted {
                Button {
                    appState.promptForAccessibilityPermission()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "hand.raised.fill")
                            .font(.caption2)
                        Text("Grant Accessibility access…")
                            .font(.caption2.weight(.semibold))
                        Spacer()
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.orange.opacity(0.12))
                    )
                }
                .buttonStyle(.plain)
            }

            if let diag = appState.configDiagnosticMessage {
                Text(diag)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            } else if let message = appState.selectedQuickActionMessage {
                Text(message)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(10)
        .frame(width: 276)
        .onAppear {
            appState.editorWindowOpener = { openWindow(id: EditorWindow.id) }
            appState.refreshEnvironmentState()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(appState.isAccessibilityTrusted ? Color.green : Color.orange)
                .frame(width: 6, height: 6)

            Text(ProductIdentity.displayName)
                .font(.subheadline.weight(.semibold))

            Spacer()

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
            .controlSize(.small)
            .frame(width: 106)
        }
    }

    private var layoutsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("WORKSPACES")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if appState.connectedDisplaysList.count > 1 {
                    Button("Span All") {
                        appState.applyAllScreensForActiveSetup()
                        dismiss()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Button("Search…") {
                    appState.isShowingQuickPickerSheet = true
                    openEditor()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10))
                .foregroundStyle(Color.accentColor)
            }

            ForEach(appState.layouts) { layout in
                let targetScreen = layout.resolvedTargetDisplay(for: appState.activeSetupProfile)
                let isRecommended = (appState.recommendedLayout()?.id == layout.id)
                HStack(spacing: 6) {
                    Button {
                        appState.selectLayout(id: layout.id)
                        openEditor()
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Text(layout.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if isRecommended {
                                    Circle()
                                        .fill(Color.green)
                                        .frame(width: 5, height: 5)
                                        .help("Recommended for current Focus / Time")
                                }
                            }
                            Text("\(targetScreen.localizedName) · \(layout.zones.count)z")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)

                    Button {
                        appState.selectLayout(id: layout.id, forceDiscardUnsaved: true)
                        appState.beginApplyPreflight(for: layout)
                        openEditor()
                    } label: {
                        Image(systemName: "checklist")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Preflight & review before applying")

                    Button("Apply") {
                        appState.selectLayout(id: layout.id, forceDiscardUnsaved: true)
                        appState.applyLayoutImmediately(layout)
                        dismiss()
                    }
                    .controlSize(.mini)
                    .buttonStyle(.borderedProminent)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                )
            }
        }
    }

    private var quickSnapStrip: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("SNAP")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("⌃⌥")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }

            QuickSnapKeys()
        }
    }

    private var footerActionsRow: some View {
        HStack(spacing: 5) {
            Button {
                appState.toggleScreenBlocking()
            } label: {
                Image(systemName: appState.isScreenBlockingActive ? "eye.fill" : "eye.slash")
                    .font(.system(size: 11))
                    .frame(width: 26, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(appState.isScreenBlockingActive ? Color.orange.opacity(0.20) : Color.primary.opacity(0.05))
                    )
            }
            .buttonStyle(.plain)
            .help(appState.isScreenBlockingActive ? "Unblock Screen" : "Block Screen")

            Button {
                appState.captureCurrentScreenIntoDraft()
                openEditor()
            } label: {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 11))
                    .frame(width: 26, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
            }
            .buttonStyle(.plain)
            .help("Capture current screen into draft")

            Button {
                appState.rotateActiveLayoutAndApply()
                dismiss()
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 11))
                    .frame(width: 26, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
            }
            .buttonStyle(.plain)
            .help("Rotate apps clockwise across zones and apply")

            Button {
                openEditor()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "slider.horizontal.below.rectangle")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Editor")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text("⌥⌘D")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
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

/// Icon plus the distinguishing ⌃⌥ key. The modifier chord is shared, so the menu shows it once.
struct QuickSnapKeys: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        HStack(spacing: 3) {
            ForEach(QuickPlacement.allCases) { placement in
                Button {
                    appState.performQuickPlacement(placement)
                } label: {
                    VStack(spacing: 0) {
                        Image(systemName: placement.systemImage)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(height: 16)
                        Text(placement.keyCap)
                            .font(.system(size: 8, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
                }
                .buttonStyle(.plain)
                .help("\(placement.title) (\(placement.commandKeys))")
            }
        }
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
        case .topLeft: return "rectangle.inset.topleft.filled"
        case .topRight: return "rectangle.inset.topright.filled"
        case .bottomLeft: return "rectangle.inset.bottomleft.filled"
        case .bottomRight: return "rectangle.inset.bottomright.filled"
        case .centered: return "rectangle.center.inset.filled"
        }
    }

    /// Stored chord. Control+Option leaves Mission Control’s Control+arrows and each app’s ⌘ keys alone.
    var chord: String {
        switch self {
        case .leftHalf: return "ctrl+opt+left"
        case .rightHalf: return "ctrl+opt+right"
        case .topHalf: return "ctrl+opt+up"
        case .bottomHalf: return "ctrl+opt+down"
        case .topLeft: return "ctrl+opt+u"
        case .topRight: return "ctrl+opt+i"
        case .bottomLeft: return "ctrl+opt+j"
        case .bottomRight: return "ctrl+opt+k"
        case .centered: return "ctrl+opt+c"
        }
    }

    /// The key that distinguishes this snap. The menu prints ⌃⌥ once beside the row.
    var keyCap: String {
        switch self {
        case .leftHalf: return "←"
        case .rightHalf: return "→"
        case .topHalf: return "↑"
        case .bottomHalf: return "↓"
        case .topLeft: return "U"
        case .topRight: return "I"
        case .bottomLeft: return "J"
        case .bottomRight: return "K"
        case .centered: return "C"
        }
    }

    var commandKeys: String { "⌃⌥\(keyCap)" }
}
