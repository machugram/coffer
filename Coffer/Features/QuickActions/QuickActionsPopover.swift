import AppKit
import SwiftUI

func workspaceModeAccentColor(_ colorName: String?) -> Color {
    switch colorName {
    case "blue": return .blue
    case "purple": return .purple
    case "green": return .green
    case "orange": return .orange
    case "pink": return .pink
    case "teal": return .teal
    default: return .accentColor
    }
}

/// Compact menu bar. Until onboarding is finished, this shows a short setup CTA.
/// After that: pick a workspace and apply; design work lives in the editor.
struct QuickActionsPopover: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if appState.library.config.preferences.hasCompletedGuidedOnboarding {
            menuBar
        } else {
            MenuBarGetStarted()
        }
    }

    private var menuBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerBar

            Divider()

            if let update = appState.availableUpdate {
                updateBanner(update)
            }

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
            appState.refreshEnvironmentState()
        }
    }

    private var updateFailed: Bool {
        if case .failed = appState.updatePhase { return true }
        return false
    }

    private func updateBanner(_ update: AvailableReleaseUpdate) -> some View {
        let blocker = appState.updateInstallBlocker
        return HStack(spacing: 6) {
            Button {
                if blocker == nil {
                    Task { await appState.installAvailableUpdate() }
                } else {
                    appState.openAvailableUpdateReleasePage()
                    dismiss()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appState.updatePhase.statusText ?? "Update available · \(update.displayTag)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(updateFailed ? Color.red : Color.primary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        if !appState.updatePhase.isBusy, !updateFailed, let blocker {
                            Text(blocker)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer()
                    if appState.updatePhase.isBusy {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text(blocker == nil ? "Update" : "Get")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(appState.updatePhase.isBusy)
            .help(blocker == nil
                  ? "Download \(update.displayTag), check it, install it and reopen Coffer"
                  : "\(blocker) Opens \(update.displayTag) on GitHub Releases.")

            if !appState.updatePhase.isBusy {
                Button {
                    appState.dismissAvailableUpdate()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .help("Dismiss \(update.displayTag) until next release")
                .accessibilityLabel("Dismiss update notification")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.accentColor.opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 0.75)
        )
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(appState.isAccessibilityTrusted ? Color.green : Color.orange)
                .frame(width: 6, height: 6)

            Text(ProductIdentity.displayName)
                .font(.subheadline.weight(.semibold))

            Spacer()
        }
    }

    private var layoutsSection: some View {
        let allDisplaysPlan = appState.allDisplaysPlan()
        let hasMultipleDisplays = appState.connectedDisplaysList.count > 1
        let countsByDisplayID = eligibleDisplayWorkspaceCounts()

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("WORKSPACES")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                if let focusSummary = appState.activeFocusFilterSummary {
                    Label(focusSummary, systemImage: "moon.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.purple)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.purple.opacity(0.14)))
                        .help("Synced with active macOS Focus Filter")
                }
                Spacer()
                if hasMultipleDisplays && !allDisplaysPlan.isReadyForMultiDisplay {
                    Label("All Displays", systemImage: "display.2")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .opacity(0.65)
                        .help(allDisplaysPlan.helpTooltip)
                }
            }

            if !appState.workspaceModes.isEmpty {
                workspaceModeSwitcherBar
            }

            if hasMultipleDisplays && allDisplaysPlan.isReadyForMultiDisplay && !appState.visibleLayouts.isEmpty {
                let badgeText = allDisplaysPlan.coveredDisplayCount < allDisplaysPlan.connectedDisplays.count
                    ? "\(allDisplaysPlan.coveredDisplayCount)/\(allDisplaysPlan.connectedDisplays.count)"
                    : "\(allDisplaysPlan.coveredDisplayCount) screens"

                Button {
                    appState.applyAllScreensForActiveSetup()
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Image(systemName: "display.2")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                            Text("Apply All Displays")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(badgeText)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                        }

                        Text(allDisplaysPlan.singleLineMappingSummary)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.accentColor.opacity(0.11))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
                .disabled(appState.isLaunchingApps)
                .help(allDisplaysPlan.helpTooltip)
            }

            if appState.layouts.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No workspaces yet")
                        .font(.caption.weight(.semibold))
                    Text("Capture this screen or open the editor to design one.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button("Capture") {
                            appState.captureCurrentScreenIntoDraft()
                            openEditor()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                        Button("Open Editor") {
                            openEditor()
                        }
                        .controlSize(.mini)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                )
            } else if appState.visibleLayouts.isEmpty, let activeMode = appState.activeWorkspaceMode {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No workspaces in '\(activeMode.name)' yet")
                        .font(.caption.weight(.semibold))
                    Text("Assign one in Editor → Workspace Settings, or create a new one.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button("Show All") {
                            appState.setActiveWorkspaceMode(nil)
                        }
                        .controlSize(.mini)
                        Button("Open Editor") {
                            openEditor()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                )
            } else {
                ScrollView(.vertical, showsIndicators: appState.visibleLayouts.count > 4) {
                    VStack(spacing: 4) {
                        ForEach(appState.visibleLayouts) { layout in
                            let hasAssignedApps = !layout.assignments.isEmpty || (layout.secondaryScreenSlices?.contains(where: { !$0.assignments.isEmpty }) ?? false)
                            let resolvedDisplayID = appState.resolvedDisplayForLayout(layout)?.id
                            let hasCompetingDisplayWorkspace = (resolvedDisplayID.flatMap { countsByDisplayID[$0] } ?? 0) > 1
                            WorkspacePopoverRow(
                                layout: layout,
                                activeProfile: appState.activeSetupProfile,
                                connectedDisplays: appState.connectedDisplaysList,
                                modeBadge: appState.activeWorkspaceModeID == nil ? appState.mode(for: layout) : nil,
                                isRecommended: appState.recommendedLayout()?.id == layout.id,
                                isLaunching: appState.isLaunchingApps && appState.selectedLayoutID == layout.id,
                                showsPinDefaultControl: hasMultipleDisplays && hasAssignedApps,
                                isPinnedDefault: appState.isPinnedAllDisplaysDefault(layout),
                                hasCompetingDisplayWorkspace: hasCompetingDisplayWorkspace,
                                onApply: {
                                    let report = appState.applyOrReviewLayout(layout, presentEditorForReview: true)
                                    if report != nil || appState.activePreflightPlan != nil {
                                        dismiss()
                                    }
                                },
                                onTogglePinDefault: {
                                    appState.togglePinnedAllDisplaysDefault(for: layout)
                                },
                                onEdit: {
                                    appState.selectLayout(id: layout.id)
                                    openEditor()
                                }
                            )
                        }
                    }
                }
                .frame(maxHeight: appState.visibleLayouts.count > 4 ? 228 : nil)
            }
        }
    }

    private var workspaceModeSwitcherBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                modePill(title: "All", color: nil, isSelected: appState.activeWorkspaceModeID == nil) {
                    appState.setActiveWorkspaceMode(nil)
                }
                ForEach(appState.workspaceModes) { mode in
                    modePill(
                        title: mode.name,
                        color: workspaceModeAccentColor(mode.colorName),
                        isSelected: appState.activeWorkspaceModeID == mode.id
                    ) {
                        appState.setActiveWorkspaceMode(mode.id)
                    }
                }
            }
        }
        .padding(.bottom, 2)
    }

    private func modePill(
        title: String,
        color: Color?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let color {
                    Circle()
                        .fill(color)
                        .frame(width: 6, height: 6)
                }
                Text(title)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? (color ?? Color.accentColor).opacity(0.16) : Color.primary.opacity(0.045))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(isSelected ? (color ?? Color.accentColor).opacity(0.45) : Color.clear, lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    private func eligibleDisplayWorkspaceCounts() -> [String: Int] {
        var counts: [String: Int] = [:]
        for layout in appState.visibleLayouts {
            let hasAssignedApps = !layout.assignments.isEmpty || (layout.secondaryScreenSlices?.contains(where: { !$0.assignments.isEmpty }) ?? false)
            guard hasAssignedApps, let resolved = appState.resolvedDisplayForLayout(layout) else { continue }
            counts[resolved.id, default: 0] += 1
        }
        return counts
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

            Menu {
                Button {
                    appState.captureCurrentScreenIntoDraft()
                    openEditor()
                } label: {
                    Label("Capture Screen", systemImage: "camera.viewfinder")
                }

                Button {
                    appState.toggleScreenBlocking()
                } label: {
                    Label(
                        appState.isScreenBlockingActive ? "Unblock Screen" : "Block Screen",
                        systemImage: appState.isScreenBlockingActive ? "eye.fill" : "eye.slash"
                    )
                }

                Button {
                    appState.rotateActiveLayoutAndApply()
                    dismiss()
                } label: {
                    Label("Rotate Apps", systemImage: "arrow.triangle.2.circlepath")
                }

                Button {
                    appState.isShowingQuickPickerSheet = true
                    openEditor()
                } label: {
                    Label("Search Workspaces…", systemImage: "magnifyingglass")
                }

                Divider()

                Button {
                    openEditor()
                    appState.openGuidedSetup()
                } label: {
                    Label("Guided Setup…", systemImage: "sparkles")
                }

                #if COFFER_AGENT
                AgentDeskCopyButton()
                #endif

                Button {
                    Task {
                        await appState.checkForUpdates(userInitiated: true)
                    }
                } label: {
                    Label(
                        appState.isCheckingForUpdates ? "Checking for Updates…" : "Check for Updates…",
                        systemImage: "arrow.triangle.2.circlepath"
                    )
                }
                .disabled(appState.isCheckingForUpdates)

                Divider()

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Label("Quit Coffer", systemImage: "power")
                }
                .keyboardShortcut("q", modifiers: .command)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
            }
            .menuStyle(.borderlessButton)
            .help("More tools")
            .accessibilityLabel("More tools")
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
    @State private var hoveredPlacement: QuickPlacement?

    var body: some View {
        HStack(spacing: 3) {
            ForEach(QuickPlacement.allCases) { placement in
                let isHovered = hoveredPlacement == placement
                Button {
                    appState.performQuickPlacement(placement)
                } label: {
                    VStack(spacing: 0) {
                        Image(systemName: placement.systemImage)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(isHovered ? Color.accentColor : .primary)
                            .frame(height: 16)
                        Text(placement.keyCap)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(isHovered ? .primary : .secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(isHovered ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(isHovered ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    hoveredPlacement = hovering ? placement : (hoveredPlacement == placement ? nil : hoveredPlacement)
                }
                .help("\(placement.title) (\(placement.commandKeys))")
                .accessibilityLabel(placement.title)
            }
        }
    }
}

/// Miniature proportional zone grid used in the menu bar, Guided Setup, and preflight sheet.
struct LayoutWireframeThumbnail: View {
    let zones: [LayoutZone]
    var assignedZoneIDs: Set<String> = []
    var highlightedZoneID: String? = nil

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                ForEach(zones) { zone in
                    let inset: CGFloat = 1
                    let rect = CGRect(
                        x: zone.rect.x * size.width,
                        y: zone.rect.y * size.height,
                        width: zone.rect.width * size.width,
                        height: zone.rect.height * size.height
                    ).insetBy(dx: inset, dy: inset)

                    let isHighlighted = highlightedZoneID == zone.id
                    let isAssigned = assignedZoneIDs.contains(zone.id)

                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(fillColor(zone: zone, isAssigned: isAssigned, isHighlighted: isHighlighted))
                        .overlay(
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .strokeBorder(
                                    isHighlighted ? Color.accentColor : Color.primary.opacity(0.22),
                                    lineWidth: isHighlighted ? 1 : 0.5
                                )
                        )
                        .frame(width: max(0, rect.width), height: max(0, rect.height))
                        .position(x: rect.midX, y: rect.midY)
                }
            }
        }
        .padding(1.5)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
        )
        .accessibilityHidden(true)
    }

    private func fillColor(zone: LayoutZone, isAssigned: Bool, isHighlighted: Bool) -> Color {
        if zone.isScreenBlocked { return Color.primary.opacity(0.45) }
        if isHighlighted { return Color.accentColor.opacity(0.38) }
        if isAssigned { return Color.accentColor.opacity(0.22) }
        return Color.primary.opacity(0.08)
    }
}

/// One workspace row in the menu bar: clicking the row applies (or opens review); the trailing button edits.
private struct WorkspacePopoverRow: View {
    let layout: SavedLayout
    let activeProfile: SetupProfile
    let connectedDisplays: [ConnectedDisplay]
    let modeBadge: WorkspaceMode?
    let isRecommended: Bool
    let isLaunching: Bool
    let showsPinDefaultControl: Bool
    let isPinnedDefault: Bool
    let hasCompetingDisplayWorkspace: Bool
    let onApply: () -> Void
    let onTogglePinDefault: () -> Void
    let onEdit: () -> Void

    @State private var isHovered = false

    private var targetScreen: DisplayReference {
        if let resolved = DisplayGeometry.resolveDisplay(
            for: layout,
            profile: activeProfile,
            connected: connectedDisplays
        ) {
            return resolved.reference
        }
        return layout.resolvedTargetDisplay(for: activeProfile)
    }

    private var assignedZoneIDs: Set<String> {
        Set(layout.assignments.map(\.zoneID))
    }

    private var assignedApps: [AssignedApp] {
        layout.assignments.map(\.app)
    }

    private var shortcutGlyphs: String? {
        guard let chord = layout.shortcut?.chord, !chord.isEmpty else { return nil }
        let glyphs = ShortcutValidator.displaySymbolString(for: chord)
        return glyphs.isEmpty ? nil : glyphs
    }

    var body: some View {
        HStack(spacing: 7) {
            Button(action: onApply) {
                HStack(spacing: 8) {
                    LayoutWireframeThumbnail(
                        zones: layout.zones,
                        assignedZoneIDs: assignedZoneIDs
                    )
                    .frame(width: 28, height: 19)

                    VStack(alignment: .leading, spacing: 2) {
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
                            if let shortcutGlyphs {
                                Text(shortcutGlyphs)
                                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 0.5)
                                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                            }
                        }

                        HStack(spacing: 4) {
                            appIconStack(assignedApps)
                            Text(targetScreen.localizedName)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if let modeBadge {
                                let modeColor = workspaceModeAccentColor(modeBadge.colorName)
                                HStack(spacing: 3) {
                                    Circle()
                                        .fill(modeColor)
                                        .frame(width: 5, height: 5)
                                    Text(modeBadge.name)
                                        .font(.system(size: 9, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(modeColor.opacity(0.12)))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isLaunching)
            .help("Click to apply '\(layout.name)', or open review if apps are missing or ambiguous")

            if isLaunching {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 22, height: 22)
            } else {
                if showsPinDefaultControl && (isPinnedDefault || isHovered || hasCompetingDisplayWorkspace) {
                    Button(action: onTogglePinDefault) {
                        Image(systemName: isPinnedDefault ? "star.fill" : "star")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(isPinnedDefault ? Color.accentColor : .secondary)
                            .frame(width: 20, height: 20)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(isHovered ? Color.primary.opacity(0.08) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                    .opacity(isPinnedDefault ? 1.0 : (isHovered ? 0.9 : 0.4))
                    .help(
                        isPinnedDefault
                            ? "Pinned as \(targetScreen.localizedName)'s default for Apply All Displays (click to unpin)"
                            : "Set '\(layout.name)' as \(targetScreen.localizedName)'s default for Apply All Displays"
                    )
                    .accessibilityLabel(
                        isPinnedDefault
                            ? "Unpin \(layout.name) as default for \(targetScreen.localizedName)"
                            : "Set \(layout.name) as default for \(targetScreen.localizedName)"
                    )
                }

                Button(action: onEdit) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(isHovered ? .primary : .secondary)
                        .frame(width: 22, height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(isHovered ? Color.primary.opacity(0.08) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .opacity(isHovered ? 1 : 0.55)
                .help("Edit '\(layout.name)' in the canvas editor")
                .accessibilityLabel("Edit \(layout.name)")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovered ? Color.accentColor.opacity(0.11) : Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isHovered ? Color.accentColor.opacity(0.32) : Color.clear, lineWidth: 0.75)
        )
        .onHover { isHovered = $0 }
    }

    private func appIconStack(_ apps: [AssignedApp]) -> some View {
        let shown = Array(apps.prefix(3))
        return HStack(spacing: -4) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, app in
                if let icon = AppIconProvider.shared.icon(forBundleIdentifier: app.bundleIdentifier) {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 12, height: 12)
                        .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                } else {
                    Image(systemName: "app.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .frame(width: 12, height: 12)
                }
            }
            if apps.count > 3 {
                Text("+\(apps.count - 3)")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 4)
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

/// First-launch menu: one job — get the user into Guided Setup.
private struct MenuBarGetStarted: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Welcome to \(ProductIdentity.displayName)")
                .font(.subheadline.weight(.semibold))

            Text("Design a named workspace on a canvas, keep it in ~/.config/coffer, and apply with a safety review.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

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

            Button {
                dismiss()
                appState.beginFirstRunSetup()
            } label: {
                Text(appState.library.config.preferences.hasCompletedEditorWalkthrough ? "Set up workspace" : "Start walkthrough")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button("Skip for now") {
                appState.completeFirstRunOnboarding(markEditorWalkthroughComplete: true)
            }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(10)
        .frame(width: 276)
    }
}

/// Copies the Cursor MCP command without parking the agent desk card in the daily menu.
private struct AgentDeskCopyButton: View {
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(CofferMCPAgentInstaller.commandPath, forType: .string)
            copied = true
        } label: {
            Label(copied ? "Copied MCP Command" : "Copy Agent Desk Command", systemImage: "server.rack")
        }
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
        guard let button = statusButton(), let window = button.window, window.isVisible else { return nil }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        guard rect.width > 0, rect.height > 0 else { return nil }
        return rect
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
