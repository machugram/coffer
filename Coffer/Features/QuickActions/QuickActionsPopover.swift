import AppKit
import SwiftUI

/// Compact menu bar. Until onboarding is finished, this shows the tool screens.
/// Done replaces them with the workspace list, snap row, and tool buttons.
struct QuickActionsPopover: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if appState.library.config.preferences.hasCompletedGuidedOnboarding {
            menuBar
        } else {
            MenuBarOnboarding()
        }
    }

    private var menuBar: some View {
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

            AgentDeskCommandCard()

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
                    .font(.system(size: 10, weight: .semibold))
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
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("⌃⌥")
                    .font(.system(size: 10, design: .monospaced))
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
            .accessibilityLabel(appState.isScreenBlockingActive ? "Unblock Screen" : "Block Screen")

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
            .accessibilityLabel("Capture current screen")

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
            .accessibilityLabel("Rotate apps across zones")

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
                        .font(.system(size: 10, design: .monospaced))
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

            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 26, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
            }
            .buttonStyle(.plain)
            .keyboardShortcut("q", modifiers: .command)
            .help("Quit Coffer")
            .accessibilityLabel("Quit Coffer")
        }
    }

    private func openEditor() {
        appState.openEditor()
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
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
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
                .accessibilityLabel(placement.title)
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

/// First-launch menu. The real controls replace this when Done is pressed.
private struct MenuBarOnboarding: View {
    @Environment(AppState.self) private var appState
    @State private var page = 0

    private let pageCount = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                HStack(spacing: 4) {
                    ForEach(0..<pageCount, id: \.self) { index in
                        Circle()
                            .fill(index == page ? Color.primary : Color.primary.opacity(0.18))
                            .frame(width: 5, height: 5)
                    }
                }
            }

            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if page == pageCount - 1 {
                AgentDeskCommandCard()
            } else {
                preview
                    .allowsHitTesting(false)
            }

            if page == pageCount - 1, !appState.isAccessibilityTrusted {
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

            HStack {
                if page > 0 {
                    Button("Back") { page -= 1 }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if page < pageCount - 1 {
                    Button("Next") { page += 1 }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                } else {
                    Button("Done") { appState.completeGuidedOnboarding() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            }
        }
        .padding(10)
        .frame(width: 276)
    }

    private var title: String {
        switch page {
        case 0: return "Workspaces"
        case 1: return "Snap"
        case 2: return "Tools"
        default: return "Agent desk"
        }
    }

    private var detail: String {
        switch page {
        case 0:
            return "Regular and Work each remember a screen. Apply places the windows. The checklist previews the move first."
        case 1:
            return "These move the focused window. Hold ⌃⌥ and press the key under the icon."
        case 2:
            return "Block covers a marked zone, or your other screens. Capture saves this screen into the editor. Rotate shifts apps across zones. Editor is ⌥⌘D."
        default:
            return "Open Coffer once. It writes ~/.config/coffer/mcp.token. In Cursor, add an MCP server named coffer and paste this command."
        }
    }

    @ViewBuilder
    private var preview: some View {
        switch page {
        case 0: workspacePreview
        case 1: QuickSnapKeys()
        case 2: toolsPreview
        default: agentDeskPreview
        }
    }

    private var workspacePreview: some View {
        let layout = appState.layouts.first
        let name = layout?.name ?? "Workspace"
        let zones = layout?.zones.count ?? 3
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("WORKSPACES")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Regular")
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                Text("Work")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text("This screen · \(zones)z")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: "checklist")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text("Apply")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.accentColor))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
        }
    }

    private var toolsPreview: some View {
        HStack(spacing: 5) {
            toolTile(symbol: "eye.slash", label: "Block")
            toolTile(symbol: "camera.viewfinder", label: "Capture")
            toolTile(symbol: "arrow.triangle.2.circlepath", label: "Rotate")
            toolTile(symbol: "slider.horizontal.below.rectangle", label: "Editor")
        }
    }

    private func toolTile(symbol: String, label: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .frame(height: 16)
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    private var agentDeskPreview: some View {
        HStack(spacing: 8) {
            Image(systemName: "server.rack")
                .font(.system(size: 14))
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                )
            VStack(alignment: .leading, spacing: 1) {
                Text("Agent desk")
                    .font(.caption.weight(.semibold))
                Text("MCP server")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
    }
}

/// The command Cursor runs. Opening Coffer copies the script to this path and writes the token beside it.
private struct AgentDeskCommandCard: View {
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Cursor MCP server coffer")
                .font(.system(size: 10, weight: .semibold))
            Text(CofferMCPAgentInstaller.commandPath)
                .font(.system(size: 10, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Button(copied ? "Copied" : "Copy command") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(CofferMCPAgentInstaller.commandPath, forType: .string)
                copied = true
            }
            .buttonStyle(.plain)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Color.accentColor)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
    }
}

enum MenuBarExtraOpener {
    static func pop() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            statusButton()?.performClick(nil)
        }
    }

    /// The status item's frame in screen coordinates, used to anchor the editor panel under the icon.
    static func statusItemScreenFrame() -> NSRect? {
        guard let button = statusButton(), let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private static func statusButton() -> NSStatusBarButton? {
        for window in NSApp.windows where window.title == "Item-0" {
            if let button = findButton(in: window.contentView) {
                return button
            }
        }
        return nil
    }

    private static func findButton(in view: NSView?) -> NSStatusBarButton? {
        guard let view else { return nil }
        if let button = view as? NSStatusBarButton { return button }
        for subview in view.subviews {
            if let button = findButton(in: subview) { return button }
        }
        return nil
    }
}
