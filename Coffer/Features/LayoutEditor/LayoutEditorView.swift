import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Canvas-first layout editor hosted in the menu-bar-anchored panel:
/// - Slim header (workspace, screen, Capture, tools)
/// - Interactive display canvas with floating zone actions and draggable dividers
/// - Bottom dock: zone tools + app tray + Save / Review / Apply
struct LayoutEditorView: View {
    @Environment(AppState.self) private var appState

    @State private var isShowingAddAppPopover = false
    @State private var isShowingWorkspaceSettingsPopover = false
    @State private var isShowingZoneOptionsPopover = false
    @State private var isShowingModesSheet = false
    @State private var customAppName = ""
    @State private var customAppBundleID = ""
    @State private var hoveredZoneID: String?
    @State private var keyDownMonitor: Any?

    private var editor: LayoutEditorViewModel { appState.editor }

    private var isAnyModalOrPopoverPresented: Bool {
        isShowingAddAppPopover ||
        isShowingWorkspaceSettingsPopover ||
        isShowingZoneOptionsPopover ||
        isShowingModesSheet ||
        appState.activePreflightPlan != nil ||
        appState.isShowingGuidedSetupSheet ||
        appState.isShowingEditorWalkthrough ||
        appState.isShowingQuickPickerSheet ||
        editor.isShowingDeleteConfirmation ||
        editor.isShowingPreviewSheet ||
        editor.pendingLayoutSwitchID != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            AccessibilityPermissionBannerView(
                isTrusted: appState.isAccessibilityTrusted,
                onPromptPermission: { appState.promptForAccessibilityPermission() },
                onResetAndPrompt: { appState.resetAndPromptForAccessibilityPermission() },
                onOpenSettings: { appState.openAccessibilitySettings() },
                onRefreshStatus: { appState.refreshPermissionStatus() }
            )
            headerBar
            banners
            Divider()
            displayCanvasSection
            Divider()
            bottomDockSection
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .overlayPreferenceValue(EditorWalkthroughAnchorKey.self) { anchors in
            if appState.isShowingEditorWalkthrough {
                GeometryReader { proxy in
                    EditorWalkthroughOverlay(
                        regions: anchors.mapValues { proxy[$0] },
                        onSkip: { appState.completeEditorWalkthrough(skipped: true) },
                        onFinish: { appState.completeEditorWalkthrough(skipped: false) }
                    )
                }
            }
        }
        .onAppear {
            appState.refreshEnvironmentState()
            installKeyDownMonitorIfNeeded()
            DispatchQueue.main.async {
                resignTextFieldFocus()
            }
            if !appState.library.config.preferences.hasCompletedEditorWalkthrough && !appState.isShowingGuidedSetupSheet {
                appState.isShowingEditorWalkthrough = true
            }
        }
        .onDisappear {
            removeKeyDownMonitor()
        }
        .onDeleteCommand {
            _ = editor.handleDeleteKeyCommand(
                isEditingTextField: Self.isEditingTextInput(in: NSApp.keyWindow),
                isModalPresented: isAnyModalOrPopoverPresented
            )
        }
        .onChange(of: editor.draft) { _, _ in
            appState.refreshPinnedScreenPreviewIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            appState.refreshEnvironmentState()
        }
        .confirmationDialog(
            "Delete layout '\(editor.draft.name)'?",
            isPresented: Bindable(editor).isShowingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete layout", role: .destructive) {
                appState.deleteSelectedLayout()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the layout file from \(appState.configRootURL.path)/layouts.")
        }
        .confirmationDialog(
            "Unsaved changes in '\(editor.draft.name)'",
            isPresented: Binding(
                get: { editor.pendingLayoutSwitchID != nil },
                set: { if !$0 { editor.pendingLayoutSwitchID = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Save and switch") {
                appState.saveAndCompletePendingLayoutSwitch()
            }
            Button("Discard changes", role: .destructive) {
                appState.confirmPendingLayoutSwitchDiscardingChanges()
            }
            Button("Stay here", role: .cancel) {
                editor.pendingLayoutSwitchID = nil
            }
        } message: {
            Text("Save your edits to ~/.config/coffer before switching layouts, or discard them.")
        }
        .sheet(
            isPresented: Binding(
                get: { appState.activePreflightPlan != nil },
                set: { if !$0 { appState.cancelApplyPreflight() } }
            )
        ) {
            ApplyPreflightSheetView()
                .environment(appState)
        }
        .sheet(isPresented: Bindable(appState).isShowingGuidedSetupSheet) {
            GuidedSetupSheetView()
                .environment(appState)
        }
        .sheet(isPresented: Bindable(appState).isShowingQuickPickerSheet) {
            QuickPlacementPickerSheetView()
                .environment(appState)
        }
        .sheet(isPresented: Bindable(editor).isShowingPreviewSheet) {
            LayoutSummarySheet(
                layout: editor.draft,
                activeProfile: appState.activeSetupProfile,
                connectedDisplays: appState.connectedDisplaysList
            )
        }
        .sheet(isPresented: $isShowingModesSheet) {
            WorkspaceModesSheetView()
                .environment(appState)
        }
    }

    // MARK: - Single-Row Slim Header Bar

    private var headerBar: some View {
        HStack(spacing: 8) {
            // Workspace Picker + Edited Dot + Library Menu
            HStack(spacing: 5) {
                Circle()
                    .fill(editor.hasUnsavedChanges ? Color.orange : Color.green)
                    .frame(width: 6, height: 6)
                    .help(editor.hasUnsavedChanges ? "Unsaved changes in draft" : "Saved to ~/.config/coffer")

                let isUnsavedNewDraft = !appState.layouts.contains(where: { $0.id == editor.draft.id })
                Picker(
                    "Workspace",
                    selection: Binding(
                        get: { isUnsavedNewDraft ? editor.draft.id : (appState.selectedLayoutID ?? editor.draft.id) },
                        set: { appState.selectLayout(id: $0) }
                    )
                ) {
                    if isUnsavedNewDraft {
                        Text("\(editor.draft.name) (unsaved)").tag(editor.draft.id)
                    }
                    ForEach(appState.layouts) { layout in
                        if let mode = appState.mode(for: layout) {
                            Text("\(layout.name) · \(mode.name)").tag(layout.id)
                        } else {
                            Text(layout.name).tag(layout.id)
                        }
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: showsConnectedScreensBar ? 170 : 140)

                Menu {
                    Button {
                        appState.createNewStarterLayout()
                    } label: {
                        Label("New Workspace", systemImage: "plus")
                    }

                    Button {
                        appState.duplicateSelectedLayout()
                    } label: {
                        Label("Duplicate '\(editor.draft.name)'", systemImage: "plus.square.on.square")
                    }

                    Button {
                        isShowingWorkspaceSettingsPopover = true
                    } label: {
                        Label("Rename & Workspace Rules…", systemImage: "slider.horizontal.3")
                    }

                    Button {
                        isShowingModesSheet = true
                    } label: {
                        Label("Workspace Modes…", systemImage: "folder.badge.gearshape")
                    }

                    Divider()

                    Button {
                        appState.exportCurrentLayoutInteractive()
                    } label: {
                        Label("Export .coffer.json…", systemImage: "square.and.arrow.up")
                    }

                    Button {
                        appState.importLayoutInteractive()
                    } label: {
                        Label("Import .coffer.json…", systemImage: "square.and.arrow.down")
                    }

                    Button {
                        appState.revealConfigFolderInFinder()
                    } label: {
                        Label("Reveal ~/.config/coffer", systemImage: "folder")
                    }

                    Button {
                        appState.refreshFromConfigOnDisk()
                    } label: {
                        Label("Reload from Disk", systemImage: "arrow.clockwise")
                    }

                    Divider()

                    Button {
                        appState.openEditorWalkthrough()
                    } label: {
                        Label("Editor Walkthrough…", systemImage: "map")
                    }

                    Button {
                        appState.openGuidedSetup()
                    } label: {
                        Label("Guided Setup…", systemImage: "sparkles")
                    }

                    Button {
                        appState.isShowingQuickPickerSheet = true
                    } label: {
                        Label("Quick Command Picker…", systemImage: "command")
                    }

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

                    Button(role: .destructive) {
                        editor.isShowingDeleteConfirmation = true
                    } label: {
                        Label("Delete Workspace…", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 13))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Workspace & library actions")
            }

            // Target Display Selector (hidden when multi-display pills bar is shown right below)
            if !showsConnectedScreensBar {
                Divider()
                    .frame(height: 14)

                Picker(
                    "Screen",
                    selection: Binding(
                        get: { editor.currentSetupDisplay },
                        set: { appState.selectTargetDisplayForActiveProfile($0) }
                    )
                ) {
                    ForEach(editor.availableDisplays, id: \.self) { display in
                        Text(display.localizedName).tag(display)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: 155)
                .help("Target monitor")
            }

            Spacer(minLength: 4)

            // Capture stays primary; secondary tools live in one menu.
            HStack(spacing: 4) {
                Button {
                    appState.captureCurrentScreenIntoDraft()
                } label: {
                    Label("Capture", systemImage: "camera.viewfinder")
                }
                .controlSize(.small)
                .help("Capture up to 8 open apps on the target display into a gapless draft")

                Menu {
                    Button {
                        appState.togglePinnedScreenPreview()
                    } label: {
                        Label(
                            appState.isScreenPreviewPinned ? "Hide Live Overlay" : "Show Live Overlay",
                            systemImage: appState.isScreenPreviewPinned ? "display.trianglebadge.exclamationmark" : "display"
                        )
                    }

                    Button {
                        appState.addVisibleWindowsToCurrentDraft()
                    } label: {
                        Label("Add Visible Apps to Empty Zones", systemImage: "plus.square.on.square")
                    }

                    Button {
                        appState.toggleScreenBlocking()
                    } label: {
                        Label(
                            appState.isScreenBlockingActive ? "Unblock Screen" : "Block Screen",
                            systemImage: appState.isScreenBlockingActive ? "eye.fill" : "eye.slash"
                        )
                    }
                } label: {
                    Image(systemName: "switch.2")
                        .font(.system(size: 12))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Overlay and screen shields")

                Button {
                    isShowingWorkspaceSettingsPopover.toggle()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .controlSize(.small)
                .help("Workspace name, hotkey, breathing gap, schedule & macOS Focus settings")
                .popover(isPresented: $isShowingWorkspaceSettingsPopover, arrowEdge: .bottom) {
                    workspaceSettingsPopover
                }

                Button {
                    appState.closeEditor()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("Close editor (Esc)")
                .accessibilityLabel("Close editor")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor))
        .editorWalkthroughAnchor(.header)
    }

    private var workspaceSettingsPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Workspace Settings")
                .font(.subheadline.weight(.semibold))

            VStack(alignment: .leading, spacing: 4) {
                Text("Name")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField(
                    "Workspace name",
                    text: Binding(
                        get: { editor.draft.name },
                        set: { editor.updateLayoutName($0) }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .onSubmit { resignTextFieldFocus() }
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Hotkey")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    ShortcutRecorderField(
                        chord: Binding(
                            get: { editor.draft.shortcut?.chord ?? "" },
                            set: { editor.updateShortcutChord($0) }
                        )
                    )
                    .frame(width: 118)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Breathing Gap")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    Picker(
                        "Gap",
                        selection: Binding(
                            get: { Int(round(editor.draft.effectiveWindowGapPoints)) },
                            set: { editor.setWindowGapPoints(Double($0)) }
                        )
                    ) {
                        Text("0pt (Flush)").tag(0)
                        Text("6pt").tag(6)
                        Text("10pt").tag(10)
                        Text("14pt").tag(14)
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 105)
                }
            }

            HStack(spacing: 10) {
                Text("Mode")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                let currentMode = appState.workspaceModes.first(where: { $0.id == editor.draft.modeID })
                Menu {
                    Button {
                        editor.setModeID(nil)
                    } label: {
                        if currentMode == nil {
                            Label("None (All)", systemImage: "checkmark")
                        } else {
                            Text("None (All)")
                        }
                    }

                    if !appState.workspaceModes.isEmpty {
                        Divider()
                        ForEach(appState.workspaceModes) { mode in
                            Button {
                                editor.setModeID(mode.id)
                            } label: {
                                if currentMode?.id == mode.id {
                                    Label(mode.name, systemImage: "checkmark")
                                } else {
                                    Text(mode.name)
                                }
                            }
                        }
                    }

                    let hasWorkMode = appState.workspaceModes.contains { $0.name.caseInsensitiveCompare("Work") == .orderedSame }
                    let hasPersonalMode = appState.workspaceModes.contains { $0.name.caseInsensitiveCompare("Personal") == .orderedSame }
                    if !hasWorkMode || !hasPersonalMode {
                        Divider()
                        if !hasPersonalMode {
                            Button {
                                if let created = appState.createWorkspaceMode(name: "Personal", colorName: "green") {
                                    editor.setModeID(created.id)
                                }
                            } label: {
                                Label("New 'Personal' Mode", systemImage: "plus")
                            }
                        }
                        if !hasWorkMode {
                            Button {
                                if let created = appState.createWorkspaceMode(name: "Work", colorName: "blue") {
                                    editor.setModeID(created.id)
                                }
                            } label: {
                                Label("New 'Work' Mode", systemImage: "plus")
                            }
                        }
                    }

                    Divider()
                    Button {
                        isShowingWorkspaceSettingsPopover = false
                        isShowingModesSheet = true
                    } label: {
                        Label("Manage Modes…", systemImage: "folder.badge.gearshape")
                    }
                } label: {
                    HStack(spacing: 5) {
                        if let currentMode {
                            Circle()
                                .fill(workspaceModeAccentColor(currentMode.colorName))
                                .frame(width: 6, height: 6)
                            Text(currentMode.name)
                        } else {
                            Text("None")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption)
                }
                .controlSize(.small)
            }

            Divider()

            HStack(spacing: 10) {
                Text("Time Schedule")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button("No Schedule") { editor.setScheduledHours(start: nil, end: nil) }
                    Button("Workday (09:00–17:00)") { editor.setScheduledHours(start: 9, end: 17) }
                    Button("Afternoon (13:00–18:00)") { editor.setScheduledHours(start: 13, end: 18) }
                    Button("Evening (18:00–23:00)") { editor.setScheduledHours(start: 18, end: 23) }
                    Button("Late Night (21:00–03:00)") { editor.setScheduledHours(start: 21, end: 3) }
                } label: {
                    Text(formattedScheduleHours)
                        .font(.caption)
                }
                .controlSize(.small)
            }

            Toggle(
                "Shield non-target displays when applied",
                isOn: Binding(
                    get: { editor.draft.effectiveScreenBlocking.blockOtherDisplays },
                    set: { editor.setBlockOtherDisplays($0) }
                )
            )
            .toggleStyle(.checkbox)
            .font(.caption)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("macOS Focus")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)

                Text("Bind this workspace to any macOS Focus under System Settings → Focus → Focus Filters.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    appState.openSystemFocusSettings()
                } label: {
                    Label("Open macOS Focus Settings…", systemImage: "moon.stars.fill")
                }
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(width: 260)
    }

    private var formattedScheduleHours: String {
        guard let start = editor.draft.focusSchedule?.startHour,
              let end = editor.draft.focusSchedule?.endHour else {
            return "None"
        }
        return String(format: "%02d:00–%02d:00", start, end)
    }

    private var updateFailed: Bool {
        if case .failed = appState.updatePhase { return true }
        return false
    }

    @ViewBuilder
    private var banners: some View {
        if let update = appState.availableUpdate {
            let blocker = appState.updateInstallBlocker
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text(appState.updatePhase.statusText ?? "Coffer \(update.displayTag) is available")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(updateFailed ? Color.red : Color.primary)
                        .lineLimit(2)
                    if !appState.updatePhase.isBusy, !updateFailed, let blocker {
                        Text(blocker)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer()
                if appState.updatePhase.isBusy {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    if blocker == nil {
                        Button("Update Now") {
                            Task { await appState.installAvailableUpdate() }
                        }
                        .controlSize(.mini)
                        .buttonStyle(.borderedProminent)
                        .help("Download \(update.displayTag), check it, install it and reopen Coffer")
                        Button("Release Notes") {
                            appState.openAvailableUpdateReleasePage()
                        }
                        .controlSize(.mini)
                        .buttonStyle(.bordered)
                        .help("Open \(update.displayTag) on GitHub Releases")
                    } else {
                        Button("Download") {
                            appState.openAvailableUpdateReleasePage()
                        }
                        .controlSize(.mini)
                        .buttonStyle(.bordered)
                        .help("\(blocker ?? "") Opens \(update.displayTag) on GitHub Releases.")
                    }

                    Button {
                        appState.dismissAvailableUpdate()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss \(update.displayTag) until next release")
                    .accessibilityLabel("Dismiss update notification")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(Color.accentColor.opacity(0.11))
        }
        if let diag = appState.configDiagnosticMessage {
            bannerRow(text: diag, icon: "exclamationmark.triangle.fill", tint: .orange) {
                appState.configDiagnosticMessage = nil
            }
        }
        if let err = editor.errorBanner {
            bannerRow(text: err, icon: "xmark.octagon.fill", tint: .red) {
                editor.errorBanner = nil
            }
        } else if let status = editor.statusBanner {
            bannerRow(text: status, icon: "checkmark.circle.fill", tint: .accentColor) {
                editor.statusBanner = nil
            }
        }
    }

    private func bannerRow(text: String, icon: String, tint: Color, onDismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(tint)
            Text(text)
                .font(.caption2)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss message")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(tint.opacity(0.10))
    }

    // MARK: - Airy Display Canvas Stage

    private var showsConnectedScreensBar: Bool {
        editor.availableDisplays.count > 1
            || editor.unpluggedTargetDisplayForActiveProfile != nil
            || editor.roleMatchedDisplayNoticeForActiveProfile != nil
    }

    private var displayCanvasSection: some View {
        VStack(spacing: 6) {
            if showsConnectedScreensBar {
                slimConnectedScreensBar
            }

            GeometryReader { outer in
                let display = editor.currentSetupDisplay
                let aspect = displayAspectRatio(for: display)
                let bezelSize = fittedCanvasSize(in: outer.size, aspectRatio: aspect)
                let menuBarHeight: CGFloat = 15
                let usableSize = CGSize(width: bezelSize.width, height: max(80, bezelSize.height - menuBarHeight))

                ZStack {
                    VStack(spacing: 0) {
                        // Slim 15pt display bezel header
                        HStack(spacing: 5) {
                            Image(systemName: "apple.logo")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                            Text(display.localizedName)
                                .font(.system(size: 10, weight: .semibold))
                            Spacer()
                            Button {
                                appState.flashZonePreviewOnPhysicalScreen(for: display)
                            } label: {
                                Label("Flash", systemImage: "sparkles.tv")
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                            .help("Flash zones on physical screen")

                            if display.pixelWidth > 0 && display.pixelHeight > 0 {
                                Text("\(display.pixelWidth)×\(display.pixelHeight)")
                                    .font(.system(size: 10).monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.horizontal, 8)
                        .frame(height: menuBarHeight)
                        .background(Color.primary.opacity(0.05))

                        // Usable display area holding gapless zones + interactive divider drag handles
                        ZStack(alignment: .topLeading) {
                            Rectangle()
                                .fill(Color.primary.opacity(0.02))

                            ForEach(editor.draft.zones) { zone in
                                zoneCell(for: zone, in: usableSize)
                            }

                            ForEach(editor.interiorDividers) { divider in
                                dividerHandle(for: divider, in: usableSize)
                            }
                        }
                        .frame(width: usableSize.width, height: usableSize.height)
                        .coordinateSpace(name: "usableCanvas")
                        .onDrop(
                            of: [.utf8PlainText, .plainText],
                            delegate: CanvasAppDropDelegate(editor: editor, canvasSize: usableSize)
                        )
                    }
                    .frame(width: bezelSize.width, height: bezelSize.height)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 210, maxHeight: .infinity)
        .editorWalkthroughAnchor(.canvas)
    }

    private var slimConnectedScreensBar: some View {
        HStack(spacing: 6) {
            ForEach(Array(editor.availableDisplays.enumerated()), id: \.element) { idx, display in
                let isTarget = (display == editor.currentSetupDisplay)
                Button {
                    appState.selectTargetDisplayForActiveProfile(display, flashOnScreen: true)
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(isTarget ? Color.accentColor : Color.secondary.opacity(0.4))
                            .frame(width: 5, height: 5)
                        Text("\(idx + 1). \(display.localizedName)")
                            .font(.system(size: 10, weight: isTarget ? .semibold : .regular))
                            .foregroundStyle(isTarget ? .primary : .secondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isTarget ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(isTarget ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
                .help("Target \(display.localizedName)")
            }

            if let unplugged = editor.unpluggedTargetDisplayForActiveProfile {
                Label("'\(unplugged.localizedName)' unplugged", systemImage: "cable.connector.slash")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            } else if let roleNotice = editor.roleMatchedDisplayNoticeForActiveProfile {
                Label(roleNotice, systemImage: "arrow.triangle.swap")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if appState.connectedDisplaysList.count > 1 {
                let allDisplaysPlan = appState.allDisplaysPlan()
                let hasAssignedApps = !editor.draft.assignments.isEmpty
                    || (editor.draft.secondaryScreenSlices?.contains(where: { !$0.assignments.isEmpty }) ?? false)
                if let savedLayout = appState.layouts.first(where: { $0.id == editor.draft.id }), hasAssignedApps {
                    let isPinned = appState.isPinnedAllDisplaysDefault(savedLayout)
                    Button {
                        appState.togglePinnedAllDisplaysDefault(for: savedLayout)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: isPinned ? "star.fill" : "star")
                                .font(.system(size: 9.5, weight: .medium))
                            Text(isPinned ? "Default" : "Set Default")
                                .font(.system(size: 10, weight: .medium))
                        }
                        .foregroundStyle(isPinned ? Color.accentColor : .secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isPinned ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(isPinned ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                    .help(
                        isPinned
                            ? "Pinned as \(editor.currentSetupDisplay.localizedName)'s default for Apply All Displays (click to unpin)"
                            : "Use '\(editor.draft.name)' for \(editor.currentSetupDisplay.localizedName) when running Apply All Displays"
                    )
                }

                Button {
                    appState.applyAllScreensForActiveSetup()
                } label: {
                    Label("Apply All", systemImage: "display.2")
                }
                .controlSize(.mini)
                .disabled(!allDisplaysPlan.isReadyForMultiDisplay || appState.isLaunchingApps)
                .help(
                    editor.hasUnsavedChanges && allDisplaysPlan.isReadyForMultiDisplay
                        ? allDisplaysPlan.helpTooltip + "\nSave current draft first to include unsaved edits."
                        : allDisplaysPlan.helpTooltip
                )
            }
        }
    }

    private func zoneCell(for zone: LayoutZone, in canvasSize: CGSize) -> some View {
        let isSelected = editor.selectedZone?.id == zone.id
        let isHovered = hoveredZoneID == zone.id
        let isDropTarget = editor.dropTargetZoneID == zone.id
        let assignedApp = editor.assignedApp(forZone: zone.id)
        let titleHint = editor.windowTitleHint(forZone: zone.id)
        let canDeleteZone = editor.draft.zones.count > 1

        let scaledGap = max(2.0, CGFloat(editor.draft.effectiveWindowGapPoints) * 0.5 + 2.0)
        let leftInset = zone.rect.minX <= 1e-3 ? scaledGap : scaledGap * 0.5
        let rightInset = zone.rect.maxX >= 1.0 - 1e-3 ? scaledGap : scaledGap * 0.5
        let topInset = zone.rect.minY <= 1e-3 ? scaledGap : scaledGap * 0.5
        let bottomInset = zone.rect.maxY >= 1.0 - 1e-3 ? scaledGap : scaledGap * 0.5
        let rawX = zone.rect.x * canvasSize.width
        let rawY = zone.rect.y * canvasSize.height
        let rawW = zone.rect.width * canvasSize.width
        let rawH = zone.rect.height * canvasSize.height
        let rect = CGRect(
            x: rawX + leftInset,
            y: rawY + topInset,
            width: max(0, rawW - leftInset - rightInset),
            height: max(0, rawH - topInset - bottomInset)
        )

        let widthPercent = Int(round(zone.rect.width * 100))
        let heightPercent = Int(round(zone.rect.height * 100))
        let showsToolbar = isSelected && rect.width >= 92 && rect.height >= 48

        return ZStack(alignment: .topTrailing) {
            Button {
                resignTextFieldFocus()
                editor.selectZone(id: zone.id)
            } label: {
                zoneCardBody(
                    zone: zone,
                    rect: rect,
                    isSelected: isSelected,
                    isHovered: isHovered,
                    isDropTarget: isDropTarget,
                    showsToolbar: showsToolbar,
                    assignedApp: assignedApp,
                    titleHint: titleHint,
                    canDeleteZone: canDeleteZone,
                    widthPercent: widthPercent,
                    heightPercent: heightPercent
                )
            }
            .buttonStyle(.plain)
            .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                    resignTextFieldFocus()
                    editor.selectZone(id: zone.id)
                    isShowingZoneOptionsPopover = true
                }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                "\(zone.label), \(widthPercent) percent wide by \(heightPercent) percent tall, " +
                (zone.isScreenBlocked ? "screen blocked, " : "") +
                (assignedApp.map { "assigned to \($0.displayName)" } ?? "unassigned")
            )
            .accessibilityHint("Click to select, double-click to edit label, or press Delete to remove.")
            .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : [.isButton])

            // Compact floating action bar on the selected zone (kept accessible to VoiceOver).
            if showsToolbar {
                selectedZoneFloatingToolbar(for: zone, canDeleteZone: canDeleteZone)
            }
        }
        .frame(width: max(0, rect.width), height: max(0, rect.height))
        .position(x: rect.midX, y: rect.midY)
        .onHover { hovering in
            hoveredZoneID = hovering ? zone.id : (hoveredZoneID == zone.id ? nil : hoveredZoneID)
        }
        .contextMenu {
            zoneContextMenu(for: zone, assignedApp: assignedApp, canDeleteZone: canDeleteZone)
        }
    }

    private func zoneCardBody(
        zone: LayoutZone,
        rect: CGRect,
        isSelected: Bool,
        isHovered: Bool,
        isDropTarget: Bool,
        showsToolbar: Bool,
        assignedApp: AssignedApp?,
        titleHint: String?,
        canDeleteZone: Bool,
        widthPercent: Int,
        heightPercent: Int
    ) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(
                    zoneFillColor(
                        isSelected: isSelected,
                        isHovered: isHovered,
                        isDropTarget: isDropTarget,
                        hasApp: assignedApp != nil,
                        isBlocked: zone.isScreenBlocked
                    )
                )

            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    zoneStrokeColor(
                        isSelected: isSelected,
                        isHovered: isHovered,
                        isDropTarget: isDropTarget,
                        isBlocked: zone.isScreenBlocked
                    ),
                    lineWidth: (isSelected || isDropTarget) ? 2.0 : (isHovered ? 1.2 : 0.75)
                )

            VStack(spacing: 4) {
                if zone.isScreenBlocked {
                    Image(systemName: "eye.slash.fill")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.9))
                    Text(zone.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                } else if let assignedApp {
                    HStack(spacing: 5) {
                        if let icon = AppIconProvider.shared.icon(forBundleIdentifier: assignedApp.bundleIdentifier) {
                            Image(nsImage: icon)
                                .resizable()
                                .frame(width: 16, height: 16)
                        } else {
                            Image(systemName: "macwindow")
                                .font(.caption2)
                        }
                        Text(assignedApp.displayName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.accentColor.opacity(0.16))
                    )
                    .draggable(assignedApp.bundleIdentifier)

                    if let hint = titleHint, !hint.isEmpty {
                        Text(hint)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text(zone.label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } else {
                    Text(zone.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if isSelected && rect.width >= 110 && rect.height >= 70 {
                        Text(canDeleteZone ? "Click app below · ⌫ delete" : "Click app below")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Text("\(widthPercent)%×\(heightPercent)%")
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(zone.isScreenBlocked ? Color.white.opacity(0.65) : Color.secondary)
            }
            .padding(.top, showsToolbar && rect.height < 110 ? 22 : 6)
            .padding(.horizontal, 6)
            .padding(.bottom, 6)
        }
        .frame(width: max(0, rect.width), height: max(0, rect.height))
        .contentShape(Rectangle())
    }

    private func selectedZoneFloatingToolbar(for zone: LayoutZone, canDeleteZone: Bool) -> some View {
        HStack(spacing: 4) {
            Button {
                resignTextFieldFocus()
                editor.splitSelectedZone(axis: .vertical)
            } label: {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain)
            .help("Split Left / Right")

            Button {
                resignTextFieldFocus()
                editor.splitSelectedZone(axis: .horizontal)
            } label: {
                Image(systemName: "rectangle.split.1x2")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain)
            .help("Split Top / Bottom")

            Button {
                resignTextFieldFocus()
                editor.toggleSelectedZoneScreenBlocked()
            } label: {
                Image(systemName: zone.isScreenBlocked ? "eye.fill" : "eye.slash")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain)
            .help(zone.isScreenBlocked ? "Unblock zone" : "Shield zone")

            if canDeleteZone {
                Button {
                    resignTextFieldFocus()
                    _ = editor.removeZone(id: zone.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.red.opacity(0.85))
                }
                .buttonStyle(.plain)
                .help("Delete '\(zone.label)' (⌫)")
            }
        }
        .foregroundStyle(zone.isScreenBlocked ? Color.white.opacity(0.9) : Color.secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(zone.isScreenBlocked ? Color.white.opacity(0.16) : Color(nsColor: .windowBackgroundColor).opacity(0.92))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
        )
        .padding(5)
    }

    @ViewBuilder
    private func zoneContextMenu(for zone: LayoutZone, assignedApp: AssignedApp?, canDeleteZone: Bool) -> some View {
        Button {
            resignTextFieldFocus()
            editor.selectZone(id: zone.id)
            editor.splitSelectedZone(axis: .vertical)
        } label: {
            Label("Split Left / Right", systemImage: "rectangle.split.2x1")
        }

        Button {
            resignTextFieldFocus()
            editor.selectZone(id: zone.id)
            editor.splitSelectedZone(axis: .horizontal)
        } label: {
            Label("Split Top / Bottom", systemImage: "rectangle.split.1x2")
        }

        Button {
            resignTextFieldFocus()
            editor.selectZone(id: zone.id)
            editor.toggleSelectedZoneScreenBlocked()
        } label: {
            Label(
                zone.isScreenBlocked ? "Unblock Zone" : "Shield Zone",
                systemImage: zone.isScreenBlocked ? "eye" : "eye.slash"
            )
        }

        if assignedApp != nil {
            Button {
                resignTextFieldFocus()
                editor.selectZone(id: zone.id)
                editor.clearAssignmentInSelectedZone()
            } label: {
                Label("Clear Assigned App", systemImage: "xmark.circle")
            }
        }

        Divider()

        Button(role: .destructive) {
            resignTextFieldFocus()
            _ = editor.removeZone(id: zone.id)
        } label: {
            Label("Delete Zone (⌫)", systemImage: "trash")
        }
        .disabled(!canDeleteZone)
    }

    private func dividerHandle(for divider: CanvasDivider, in canvasSize: CGSize) -> some View {
        InteractiveDividerHandle(divider: divider, canvasSize: canvasSize, editor: editor)
    }

    private func zoneFillColor(isSelected: Bool, isHovered: Bool, isDropTarget: Bool, hasApp: Bool, isBlocked: Bool) -> Color {
        if isBlocked {
            return Color.black.opacity(isSelected ? 0.82 : 0.72)
        }
        if isDropTarget {
            return Color.accentColor.opacity(0.24)
        }
        if isSelected {
            return Color.accentColor.opacity(0.13)
        }
        if isHovered {
            return Color.primary.opacity(hasApp ? 0.085 : 0.055)
        }
        if hasApp {
            return Color.primary.opacity(0.055)
        }
        return Color.primary.opacity(0.025)
    }

    private func zoneStrokeColor(isSelected: Bool, isHovered: Bool, isDropTarget: Bool, isBlocked: Bool) -> Color {
        if isDropTarget || isSelected {
            return Color.accentColor
        }
        if isHovered {
            return Color.accentColor.opacity(0.45)
        }
        if isBlocked {
            return Color.primary.opacity(0.40)
        }
        return Color.primary.opacity(0.15)
    }

    private func displayAspectRatio(for display: DisplayReference) -> CGFloat {
        guard display.pixelHeight > 0 else { return 16.0 / 10.0 }
        return max(1.15, min(2.45, CGFloat(display.pixelWidth) / CGFloat(display.pixelHeight)))
    }

    private func fittedCanvasSize(in available: CGSize, aspectRatio: CGFloat) -> CGSize {
        let safeW = max(160, available.width)
        let safeH = max(130, available.height)
        let widthLimitedHeight = safeW / aspectRatio
        if widthLimitedHeight <= safeH {
            return CGSize(width: safeW, height: widthLimitedHeight)
        } else {
            return CGSize(width: safeH * aspectRatio, height: safeH)
        }
    }

    // MARK: - Unified Slim Bottom Dock (Zone Tools + Compact App Pills + Action Bar)

    private var bottomDockSection: some View {
        VStack(spacing: 6) {
            // Zone tools + running apps (snap lives on the keyboard / menu bar)
            HStack(spacing: 8) {
                // Selected Zone Mini-Inspector
                HStack(spacing: 4) {
                    ControlGroup {
                        Button {
                            resignTextFieldFocus()
                            editor.addZone()
                        } label: {
                            Image(systemName: "plus.rectangle")
                        }
                        .help("Add zone")

                        Button {
                            resignTextFieldFocus()
                            editor.splitSelectedZone(axis: .vertical)
                        } label: {
                            Image(systemName: "rectangle.split.2x1")
                        }
                        .disabled(editor.selectedZone == nil)
                        .help("Split Left / Right")

                        Button {
                            resignTextFieldFocus()
                            editor.splitSelectedZone(axis: .horizontal)
                        } label: {
                            Image(systemName: "rectangle.split.1x2")
                        }
                        .disabled(editor.selectedZone == nil)
                        .help("Split Top / Bottom")

                        Button(role: .destructive) {
                            resignTextFieldFocus()
                            editor.removeSelectedZone()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .disabled(editor.draft.zones.count <= 1)
                        .help("Delete selected zone (⌫)")
                    }
                    .controlSize(.small)

                    Menu {
                        ForEach(LayoutPreset.allCases) { preset in
                            Button(preset.title) {
                                resignTextFieldFocus()
                                editor.applyPreset(preset)
                            }
                        }
                        Divider()
                        Button {
                            resignTextFieldFocus()
                            editor.rotateZoneAppsClockwise()
                        } label: {
                            Label("Rotate Apps Clockwise", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(editor.draft.assignments.isEmpty || editor.draft.zones.count < 2)
                    } label: {
                        Image(systemName: "square.grid.2x2")
                    }
                    .controlSize(.small)
                    .help("Grid presets & rotate apps")

                    if let selected = editor.selectedZone {
                        Button {
                            isShowingZoneOptionsPopover.toggle()
                        } label: {
                            HStack(spacing: 3) {
                                Text(selected.label)
                                    .font(.caption2.weight(.medium))
                                    .lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                            )
                        }
                        .buttonStyle(.plain)
                        .help("Edit zone name, window/repo title hint, or cold-start launch path")
                        .popover(isPresented: $isShowingZoneOptionsPopover, arrowEdge: .top) {
                            zoneOptionsPopover(for: selected)
                        }
                    }
                }

                Divider()
                    .frame(height: 16)

                // Sleek Horizontal App Pills
                if editor.trayApps.isEmpty {
                    Button("Load Running Apps") {
                        editor.refreshRunningAppsIntoTray()
                    }
                    .controlSize(.mini)
                    Spacer()
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(editor.trayApps, id: \.bundleIdentifier) { app in
                                compactAppPill(for: app)
                            }
                        }
                        .padding(.trailing, editor.trayApps.count > 4 ? 14 : 0)
                    }
                    .mask(
                        HStack(spacing: 0) {
                            Rectangle()
                            if editor.trayApps.count > 4 {
                                LinearGradient(
                                    colors: [.black, .clear],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                                .frame(width: 16)
                            }
                        }
                    )
                }

                // Refresh / Add Custom App Menu
                Menu {
                    Button {
                        editor.refreshRunningAppsIntoTray()
                    } label: {
                        Label("Refresh Running Apps", systemImage: "arrow.clockwise")
                    }
                    Button {
                        isShowingAddAppPopover = true
                    } label: {
                        Label("Add Custom App…", systemImage: "plus.app")
                    }
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Refresh running apps or add custom bundle ID")
                .popover(isPresented: $isShowingAddAppPopover) {
                    addAppPopover
                }
            }
            .editorWalkthroughAnchor(.apps)

            // Row 2: Slim Footer Bar
            HStack(spacing: 8) {
                // Quick-glance active workspace metadata pills (click to edit)
                Button {
                    isShowingWorkspaceSettingsPopover = true
                } label: {
                    HStack(spacing: 6) {
                        if let sc = editor.draft.shortcut, !sc.chord.isEmpty {
                            Text(ShortcutValidator.displaySymbolString(for: sc.chord))
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.primary.opacity(0.07)))
                        }
                        Text("Gap \(Int(editor.draft.effectiveWindowGapPoints))pt")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)

                        if let focusBadge = editor.draft.focusSchedule?.badgeSummary {
                            Text("· \(focusBadge)")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
                .help("Click to configure hotkey, window gap, and schedule")

                Text("· ⇥ zone · ⌘Z undo · ⌫ delete")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)

                Spacer()

                if editor.canUndoDraftEdit {
                    Button {
                        editor.undoDraftEdit()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .controlSize(.small)
                    .help("Undo canvas edit (⌘Z)")
                    .accessibilityLabel("Undo canvas edit")
                }

                if appState.canUndoLastApply {
                    Button {
                        appState.undoLastLayoutApplication()
                    } label: {
                        Label("Undo Apply", systemImage: "arrow.uturn.backward.circle")
                    }
                    .controlSize(.small)
                    .help("Restore window positions before last apply")
                }

                if editor.hasUnsavedChanges {
                    Button("Revert") {
                        editor.revertUnsavedChanges()
                    }
                    .controlSize(.small)
                }

                Button("Save") {
                    appState.saveCurrentDraft()
                }
                .controlSize(.small)
                .keyboardShortcut("s", modifiers: [.command])

                Button("Review…") {
                    appState.beginApplyPreflightForCurrentDraft()
                }
                .controlSize(.small)
                .help("Always open the preflight sheet before applying")

                Button {
                    _ = appState.applyOrReviewLayout(presentEditorForReview: false)
                } label: {
                    if appState.isLaunchingApps {
                        HStack(spacing: 4) {
                            ProgressView()
                                .controlSize(.mini)
                            Text("Opening…")
                        }
                    } else {
                        Label("Apply", systemImage: "play.fill")
                    }
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .disabled(appState.isLaunchingApps)
                .keyboardShortcut(.return, modifiers: [.command])
                .help("Apply now, or open review when apps are missing or ambiguous (⌘↩)")
            }
            .editorWalkthroughAnchor(.apply)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func compactAppPill(for app: AssignedApp) -> some View {
        let assignedZone = editor.assignedZone(forApp: app.bundleIdentifier)
        let isAssignedToSelected = assignedZone?.id != nil && assignedZone?.id == editor.selectedZone?.id

        return HStack(spacing: 4) {
            Button {
                resignTextFieldFocus()
                editor.assignAppToSelectedZone(app)
            } label: {
                HStack(spacing: 4) {
                    if let icon = AppIconProvider.shared.icon(forBundleIdentifier: app.bundleIdentifier) {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 13, height: 13)
                    } else {
                        Image(systemName: "app.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }

                    Text(app.displayName)
                        .font(.system(size: 11, weight: assignedZone != nil ? .semibold : .regular))
                        .lineLimit(1)

                    if let assignedZone {
                        Text(assignedZone.label)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(isAssignedToSelected ? Color.accentColor : .secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.primary.opacity(0.07))
                            )
                    }
                }
            }
            .buttonStyle(.plain)
            .help("Click to assign \(app.displayName) to selected zone, or drag onto any zone")

            if assignedZone != nil {
                Button {
                    resignTextFieldFocus()
                    editor.unassignApp(bundleIdentifier: app.bundleIdentifier)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Unassign \(app.displayName)")
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3.5)
        .background(
            Capsule(style: .continuous)
                .fill(isAssignedToSelected ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.05))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(
                    isAssignedToSelected ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.10),
                    lineWidth: 0.75
                )
        )
        .draggable(app.bundleIdentifier)
    }

    private func zoneOptionsPopover(for zone: LayoutZone) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Zone Inspector — \(zone.label)")
                .font(.caption.weight(.semibold))

            VStack(alignment: .leading, spacing: 3) {
                Text("Zone Label")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                TextField(
                    "Zone label",
                    text: Binding(
                        get: { editor.selectedZone?.label ?? zone.label },
                        set: { editor.updateSelectedZoneLabel($0) }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .onSubmit { resignTextFieldFocus() }
            }

            if editor.assignedApp(forZone: zone.id) != nil {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Window / Repo Title Hint")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField(
                        "e.g. door or payments-api",
                        text: Binding(
                            get: { editor.windowTitleHint(forZone: zone.id) ?? "" },
                            set: { editor.updateSelectedZoneWindowTitleHint($0) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .onSubmit { resignTextFieldFocus() }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("Cold-Start Launch Path / URL")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField(
                        "~/path or https://…",
                        text: Binding(
                            get: { editor.launchTarget(forZone: zone.id) ?? "" },
                            set: { editor.updateSelectedZoneLaunchTarget($0) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .onSubmit { resignTextFieldFocus() }
                }

                Button("Clear Assigned App") {
                    editor.clearAssignmentInSelectedZone()
                    isShowingZoneOptionsPopover = false
                }
                .controlSize(.small)
            }
        }
        .padding(10)
        .frame(width: 220)
    }

    private var addAppPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Add App to Tray")
                .font(.subheadline.weight(.semibold))

            Button {
                pickApplicationBundleForTray()
            } label: {
                Label("Choose from Applications…", systemImage: "app.badge.checkmark")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Divider()

            Text("Or enter manually")
                .font(.caption2)
                .foregroundStyle(.secondary)

            TextField("App name (e.g. Xcode)", text: $customAppName)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
            TextField("Bundle ID (e.g. com.apple.dt.Xcode)", text: $customAppBundleID)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
            HStack {
                Spacer()
                Button("Cancel") {
                    isShowingAddAppPopover = false
                }
                .controlSize(.small)
                Button("Add & Assign") {
                    editor.addCustomAppToTray(
                        displayName: customAppName,
                        bundleIdentifier: customAppBundleID
                    )
                    customAppName = ""
                    customAppBundleID = ""
                    isShowingAddAppPopover = false
                }
                .controlSize(.small)
                .disabled(
                    customAppName.trimmingCharacters(in: .whitespaces).isEmpty ||
                    customAppBundleID.trimmingCharacters(in: .whitespaces).isEmpty
                )
            }
        }
        .padding(10)
        .frame(width: 248)
    }

    private func pickApplicationBundleForTray() {
        let panel = NSOpenPanel()
        panel.title = "Choose an Application"
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier, !bundleID.isEmpty else {
            editor.errorBanner = "Could not read a bundle identifier from \(url.lastPathComponent)."
            return
        }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        editor.addCustomAppToTray(displayName: name, bundleIdentifier: bundleID)
        isShowingAddAppPopover = false
    }

    // MARK: - Keyboard Focus & Delete-Zone / Tab-Cycle Shortcut Handling

    private func resignTextFieldFocus() {
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    private static func isEditingTextInput(in window: NSWindow?) -> Bool {
        guard let responder = window?.firstResponder else { return false }
        return responder is NSText
    }

    private func installKeyDownMonitorIfNeeded() {
        guard keyDownMonitor == nil else { return }
        keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let window = event.window,
                  window.isKeyWindow,
                  window.attachedSheet == nil,
                  (!(window is NSPanel) || window is EditorPanel) else {
                return event
            }

            let isEditingText = Self.isEditingTextInput(in: window)
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])

            // Escape exits an active text field first, or closes the editor panel when no modal/popover is open.
            if event.keyCode == 53, !isAnyModalOrPopoverPresented {
                if isEditingText {
                    window.makeFirstResponder(nil)
                } else {
                    appState.closeEditor()
                }
                return nil
            }

            // ⌘Z / ⇧⌘Z undo & redo canvas draft edits when not typing in a text field.
            if !isEditingText, !isAnyModalOrPopoverPresented,
               event.charactersIgnoringModifiers?.lowercased() == "z" {
                if mods == [.command], editor.undoDraftEdit() {
                    return nil
                }
                if mods == [.command, .shift], editor.redoDraftEdit() {
                    return nil
                }
            }

            // Allow Tab (keyCode 48) when not editing text to cycle through canvas zones.
            if event.keyCode == 48, !isEditingText, !isAnyModalOrPopoverPresented {
                let isShift = event.modifierFlags.contains(.shift)
                editor.selectNextZone(reverse: isShift)
                return nil
            }

            guard LayoutEditorViewModel.isDeleteZoneKeyEvent(
                keyCode: event.keyCode,
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                modifierFlags: event.modifierFlags
            ) else {
                return event
            }

            if editor.handleDeleteKeyCommand(
                isEditingTextField: isEditingText,
                isModalPresented: isAnyModalOrPopoverPresented
            ) {
                return nil
            }
            return event
        }
    }

    private func removeKeyDownMonitor() {
        if let monitor = keyDownMonitor {
            NSEvent.removeMonitor(monitor)
            keyDownMonitor = nil
        }
    }
}

private struct WorkspaceModesSheetView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var newModeName = ""
    @State private var newModeColor = WorkspaceMode.defaultPalette[0]
    @State private var editingModeID: String?
    @State private var editingModeName = ""

    private var hasPersonalMode: Bool {
        appState.workspaceModes.contains { $0.name.caseInsensitiveCompare("Personal") == .orderedSame }
    }

    private var hasWorkMode: Bool {
        appState.workspaceModes.contains { $0.name.caseInsensitiveCompare("Work") == .orderedSame }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Workspace Modes")
                    .font(.headline)
                Text("Group workspaces into modes like Personal or Work. Modes stay hidden until you create one.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !hasPersonalMode || !hasWorkMode {
                HStack(spacing: 6) {
                    if !hasPersonalMode {
                        Button("+ Personal") {
                            _ = appState.createWorkspaceMode(name: "Personal", colorName: "green")
                        }
                        .controlSize(.small)
                    }
                    if !hasWorkMode {
                        Button("+ Work") {
                            _ = appState.createWorkspaceMode(name: "Work", colorName: "blue")
                        }
                        .controlSize(.small)
                    }
                }
            }

            HStack(spacing: 8) {
                Menu {
                    ForEach(WorkspaceMode.defaultPalette, id: \.self) { colorName in
                        Button {
                            newModeColor = colorName
                        } label: {
                            Label(colorName.capitalized, systemImage: newModeColor == colorName ? "checkmark.circle.fill" : "circle.fill")
                        }
                    }
                } label: {
                    Circle()
                        .fill(workspaceModeAccentColor(newModeColor))
                        .frame(width: 12, height: 12)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Pick mode accent color")

                TextField("New mode name…", text: $newModeName)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .onSubmit(addMode)

                Button("Add", action: addMode)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(newModeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            Divider()

            if appState.workspaceModes.isEmpty {
                Text("No modes created yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 14)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(appState.workspaceModes) { mode in
                            let count = appState.layoutCount(inMode: mode.id)
                            HStack(spacing: 8) {
                                Menu {
                                    ForEach(WorkspaceMode.defaultPalette, id: \.self) { colorName in
                                        Button {
                                            appState.updateWorkspaceModeColor(id: mode.id, colorName: colorName)
                                        } label: {
                                            Label(
                                                colorName.capitalized,
                                                systemImage: mode.colorName == colorName ? "checkmark.circle.fill" : "circle.fill"
                                            )
                                        }
                                    }
                                } label: {
                                    Circle()
                                        .fill(workspaceModeAccentColor(mode.colorName))
                                        .frame(width: 10, height: 10)
                                }
                                .menuStyle(.borderlessButton)
                                .fixedSize()

                                if editingModeID == mode.id {
                                    TextField("Mode name", text: $editingModeName)
                                        .textFieldStyle(.roundedBorder)
                                        .controlSize(.small)
                                        .onSubmit { commitRename(mode.id) }
                                    Button("Save") {
                                        commitRename(mode.id)
                                    }
                                    .controlSize(.mini)
                                } else {
                                    Text(mode.name)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(count == 1 ? "1 workspace" : "\(count) workspaces")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Button {
                                        editingModeID = mode.id
                                        editingModeName = mode.name
                                    } label: {
                                        Image(systemName: "pencil")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Rename '\(mode.name)'")
                                }

                                Button(role: .destructive) {
                                    if editingModeID == mode.id {
                                        editingModeID = nil
                                    }
                                    appState.deleteWorkspaceMode(id: mode.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Remove mode (keeps all workspaces, marks them uncategorized)")
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.primary.opacity(0.04))
                            )
                        }
                    }
                }
                .frame(maxHeight: 190)
            }

            Divider()

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 360)
    }

    private func addMode() {
        let trimmed = newModeName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if appState.createWorkspaceMode(name: trimmed, colorName: newModeColor) != nil {
            newModeName = ""
            let nextIndex = (WorkspaceMode.defaultPalette.firstIndex(of: newModeColor) ?? 0) + 1
            newModeColor = WorkspaceMode.defaultPalette[nextIndex % WorkspaceMode.defaultPalette.count]
        }
    }

    private func commitRename(_ modeID: String) {
        appState.renameWorkspaceMode(id: modeID, to: editingModeName)
        editingModeID = nil
    }
}

private struct LayoutSummarySheet: View {
    let layout: SavedLayout
    let activeProfile: SetupProfile
    let connectedDisplays: [ConnectedDisplay]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let targetScreen = DisplayGeometry.resolveDisplay(
            for: layout,
            profile: activeProfile,
            connected: connectedDisplays
        )?.reference ?? layout.resolvedTargetDisplay(for: activeProfile)

        VStack(alignment: .leading, spacing: 10) {
            Text("Layout Summary — \(layout.name)")
                .font(.headline)
            Text("Target screen: \(targetScreen.localizedName)")
                .font(.caption)
                .foregroundStyle(.secondary)

            Divider()

            ForEach(layout.zones) { zone in
                let app = ZonePartitionEngine.assignedApp(forZone: zone.id, in: layout)
                HStack {
                    Text(zone.label)
                        .font(.subheadline.weight(.medium))
                        .frame(width: 110, alignment: .leading)
                    Text("\(Int(round(zone.rect.width * 100)))% × \(Int(round(zone.rect.height * 100)))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(zone.isScreenBlocked ? "Screen-blocked" : (app?.displayName ?? "Unassigned"))
                        .font(.caption)
                }
            }

            Divider()

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 400)
    }
}

private struct CanvasAppDropDelegate: DropDelegate {
    let editor: LayoutEditorViewModel
    let canvasSize: CGSize

    func dropEntered(info: DropInfo) {
        updateTarget(info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        updateTarget(info)
        return DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) {
        editor.dropTargetZoneID = nil
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let zoneID = zoneID(at: info.location),
              let provider = info.itemProviders(for: [.utf8PlainText, .plainText]).first
        else {
            editor.dropTargetZoneID = nil
            return false
        }
        let editor = editor
        let progress = provider.loadTransferable(type: String.self) { result in
            Task { @MainActor in
                if case .success(let bundleID) = result {
                    _ = editor.handleDroppedBundleIdentifier(bundleID, onZone: zoneID)
                }
                editor.dropTargetZoneID = nil
                editor.keepDropLoadAlive(nil)
            }
        }
        editor.keepDropLoadAlive(progress)
        return true
    }

    private func updateTarget(_ info: DropInfo) {
        editor.dropTargetZoneID = zoneID(at: info.location)
    }

    private func zoneID(at point: CGPoint) -> String? {
        ZonePartitionEngine.zoneID(atCanvasPoint: point, canvasSize: canvasSize, in: editor.draft.zones)
    }
}

/// Tactile divider handle with resize cursor on hover, magnetic snap stops (hold ⌥ to bypass),
/// single-step undo checkpointing, and a live split-ratio badge while dragging.
private struct InteractiveDividerHandle: View {
    let divider: CanvasDivider
    let canvasSize: CGSize
    let editor: LayoutEditorViewModel

    @State private var isHovered = false
    @State private var isDragging = false

    private var spanLength: CGFloat {
        divider.isVertical
            ? CGFloat(divider.spanEnd - divider.spanStart) * canvasSize.height
            : CGFloat(divider.spanEnd - divider.spanStart) * canvasSize.width
    }

    private var centerX: CGFloat {
        divider.isVertical
            ? CGFloat(divider.position) * canvasSize.width
            : CGFloat((divider.spanStart + divider.spanEnd) * 0.5) * canvasSize.width
    }

    private var centerY: CGFloat {
        divider.isVertical
            ? CGFloat((divider.spanStart + divider.spanEnd) * 0.5) * canvasSize.height
            : CGFloat(divider.position) * canvasSize.height
    }

    private var splitBadgeText: String {
        let first = Int(round(divider.position * 100))
        return "\(first)% | \(100 - first)%"
    }

    var body: some View {
        let active = isHovered || isDragging
        return ZStack {
            Rectangle()
                .fill(Color.clear)
                .frame(
                    width: divider.isVertical ? 14 : max(20, spanLength - 10),
                    height: divider.isVertical ? max(20, spanLength - 10) : 14
                )

            Capsule(style: .continuous)
                .fill(Color.accentColor.opacity(active ? 0.95 : 0.6))
                .frame(
                    width: divider.isVertical ? (active ? 4.5 : 3) : (active ? 28 : 22),
                    height: divider.isVertical ? (active ? 28 : 22) : (active ? 4.5 : 3)
                )
                .animation(.easeOut(duration: 0.12), value: active)

            if isDragging {
                Text(splitBadgeText)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.accentColor))
                    .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                    .offset(x: divider.isVertical ? 0 : 0, y: divider.isVertical ? -22 : -18)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .position(x: centerX, y: centerY)
        .onHover { hovering in
            if hovering && !isHovered {
                (divider.isVertical ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push()
            } else if !hovering && isHovered {
                NSCursor.pop()
            }
            isHovered = hovering
        }
        .onDisappear {
            if isHovered {
                NSCursor.pop()
                isHovered = false
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named("usableCanvas"))
                .onChanged { value in
                    if !isDragging {
                        isDragging = true
                        editor.beginInteractiveDividerDrag()
                    }
                    let raw: Double
                    if divider.isVertical {
                        raw = Double(value.location.x / max(1, canvasSize.width))
                    } else {
                        raw = Double(value.location.y / max(1, canvasSize.height))
                    }
                    let bypassSnap = NSEvent.modifierFlags.contains(.option)
                    let snapped = LayoutEditorViewModel.snappedDividerPosition(raw, bypassSnap: bypassSnap)
                    editor.dragInteriorDivider(
                        isVertical: divider.isVertical,
                        currentBoundary: divider.position,
                        toNormalizedPosition: snapped
                    )
                }
                .onEnded { _ in
                    isDragging = false
                    editor.endInteractiveDividerDrag()
                }
        )
        .help(divider.isVertical ? "Drag to resize columns (hold ⌥ for free positioning)" : "Drag to resize rows (hold ⌥ for free positioning)")
    }
}

/// Press-to-record macOS shortcut control that stores dotfiles chords (`opt+cmd+1`) and renders keycap glyphs (`⌥⌘1`).
private struct ShortcutRecorderField: View {
    @Binding var chord: String

    @State private var isRecording = false
    @State private var monitor: Any?

    private var displayLabel: String {
        if isRecording { return "Press shortcut…" }
        let glyphs = ShortcutValidator.displaySymbolString(for: chord)
        return glyphs.isEmpty ? "Record…" : glyphs
    }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                toggleRecording()
            } label: {
                Text(displayLabel)
                    .font(.system(size: 11, weight: isRecording ? .medium : .semibold, design: .monospaced))
                    .foregroundStyle(isRecording ? Color.accentColor : (chord.isEmpty ? .secondary : .primary))
                    .frame(maxWidth: .infinity)
                    .frame(height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(isRecording ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(isRecording ? Color.accentColor : Color.primary.opacity(0.14), lineWidth: isRecording ? 1.25 : 0.75)
                    )
            }
            .buttonStyle(.plain)
            .help("Click, then press a modifier + key combination (Esc to cancel)")

            if !chord.isEmpty && !isRecording {
                Button {
                    chord = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear shortcut")
                .accessibilityLabel("Clear shortcut")
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Escape cancels recording
                stopRecording()
                return nil
            }
            let mods = event.modifierFlags.intersection([.control, .option, .shift, .command])
            guard !mods.isEmpty else { return nil }
            guard let keyToken = Self.keyToken(for: event) else { return nil }
            var tokens: [String] = []
            if mods.contains(.control) { tokens.append("ctrl") }
            if mods.contains(.option) { tokens.append("opt") }
            if mods.contains(.shift) { tokens.append("shift") }
            if mods.contains(.command) { tokens.append("cmd") }
            tokens.append(keyToken)
            chord = ShortcutValidator.normalize(tokens.joined(separator: "+"))
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private static func keyToken(for event: NSEvent) -> String? {
        switch event.keyCode {
        case 0x31: return "space"
        case 0x24: return "return"
        case 0x30: return "tab"
        case 0x33: return "delete"
        case 0x7B: return "left"
        case 0x7C: return "right"
        case 0x7D: return "down"
        case 0x7E: return "up"
        case 0x7A: return "f1"
        case 0x78: return "f2"
        case 0x63: return "f3"
        case 0x76: return "f4"
        case 0x60: return "f5"
        case 0x61: return "f6"
        case 0x62: return "f7"
        case 0x64: return "f8"
        case 0x65: return "f9"
        case 0x6D: return "f10"
        case 0x67: return "f11"
        case 0x6F: return "f12"
        default:
            guard let chars = event.charactersIgnoringModifiers?.lowercased(),
                  chars.count == 1,
                  HotkeyChordParser.spec(for: "cmd+\(chars)") != nil else {
                return nil
            }
            return chars
        }
    }
}
