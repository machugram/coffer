import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Compact, low-chrome macOS canvas-first layout editor, shown inside the menu bar popover:
/// - Single-row 38pt header bar (workspace picker, Regular/Work segmented toggle, screen selector, Capture, Overlay, Shield, Settings popover)
/// - Airy interactive display canvas with floating per-zone quick actions (`Split L/R`, `Split T/B`, `Shield`, `Delete ⌫`) and draggable dividers
/// - Slim unified bottom dock (compact zone toolbar, horizontal app pills, and footer actions)
struct LayoutEditorView: View {
    @Environment(AppState.self) private var appState

    @State private var isShowingAddAppPopover = false
    @State private var isShowingWorkspaceSettingsPopover = false
    @State private var isShowingZoneOptionsPopover = false
    @State private var customAppName = ""
    @State private var customAppBundleID = ""
    @State private var keyDownMonitor: Any?

    private var editor: LayoutEditorViewModel { appState.editor }

    private var isAnyModalOrPopoverPresented: Bool {
        isShowingAddAppPopover ||
        isShowingWorkspaceSettingsPopover ||
        isShowingZoneOptionsPopover ||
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
                        onFinish: { appState.completeEditorWalkthrough() }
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
            if !appState.library.config.preferences.hasCompletedEditorWalkthrough {
                appState.isShowingEditorWalkthrough = true
            } else {
                appState.revealMenuBarOnboardingIfNeeded()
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
            LayoutSummarySheet(layout: editor.draft, activeProfile: appState.activeSetupProfile)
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

                Picker(
                    "Workspace",
                    selection: Binding(
                        get: { appState.selectedLayoutID ?? editor.draft.id },
                        set: { appState.selectLayout(id: $0) }
                    )
                ) {
                    ForEach(appState.layouts) { layout in
                        Text(layout.name).tag(layout.id)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 135)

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
                        Label("Editor Walkthrough…", systemImage: "sparkles")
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

            Divider()
                .frame(height: 14)

            // Regular / Work Setup Segmented Control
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
            .frame(width: 108)
            .help("Switch between Regular (laptop/home) and Work (desk) screen routing")

            // Target Display Selector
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
            .help("Target monitor for \(appState.activeSetupProfile.title) setup")

            Spacer(minLength: 4)

            // Compact Utility Buttons
            HStack(spacing: 4) {
                Button {
                    appState.togglePinnedScreenPreview()
                } label: {
                    Image(systemName: appState.isScreenPreviewPinned ? "display.trianglebadge.exclamationmark" : "display")
                }
                .controlSize(.small)
                .tint(appState.isScreenPreviewPinned ? .accentColor : nil)
                .help(appState.isScreenPreviewPinned ? "Hide live zone overlay on physical monitor" : "Project live zones onto physical monitor")

                Button {
                    appState.captureCurrentScreenIntoDraft()
                } label: {
                    Label("Capture", systemImage: "camera.viewfinder")
                }
                .controlSize(.small)
                .help("Capture up to 8 open apps on the target display into a gapless draft")

                Button {
                    appState.addVisibleWindowsToCurrentDraft()
                } label: {
                    Image(systemName: "plus.square.on.square")
                }
                .controlSize(.small)
                .help("Add visible unassigned apps into empty zones of this layout (does not replace the partition)")

                Button {
                    appState.toggleScreenBlocking()
                } label: {
                    Image(systemName: appState.isScreenBlockingActive ? "eye.fill" : "eye.slash")
                }
                .controlSize(.small)
                .tint(appState.isScreenBlockingActive ? .orange : nil)
                .help(appState.isScreenBlockingActive ? "Turn off Screen Blocking shields" : "Activate Screen Blocking privacy/focus shields")

                Button {
                    isShowingWorkspaceSettingsPopover.toggle()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .controlSize(.small)
                .help("Workspace name, hotkey, breathing gap, Focus Mode & screen shield settings")
                .popover(isPresented: $isShowingWorkspaceSettingsPopover, arrowEdge: .bottom) {
                    workspaceSettingsPopover
                }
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
                    TextField(
                        "opt+cmd+1",
                        text: Binding(
                            get: { editor.draft.shortcut?.chord ?? "" },
                            set: { editor.updateShortcutChord($0) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .font(.caption.monospaced())
                    .frame(width: 110)
                    .onSubmit { resignTextFieldFocus() }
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

            Divider()

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("macOS Focus Mode")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    Picker(
                        "Focus Mode",
                        selection: Binding(
                            get: { editor.draft.focusSchedule?.focusMode ?? .none },
                            set: { editor.setFocusModeBinding($0) }
                        )
                    ) {
                        ForEach(FocusModeKind.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Time Schedule")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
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

            Toggle(
                "Auto-shield other screens during Focus Mode",
                isOn: Binding(
                    get: { editor.draft.focusSchedule?.autoShieldOnFocus ?? false },
                    set: { editor.setAutoShieldOnFocus($0) }
                )
            )
            .toggleStyle(.checkbox)
            .font(.caption)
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

    @ViewBuilder
    private var banners: some View {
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

    private var displayCanvasSection: some View {
        VStack(spacing: 6) {
            if editor.availableDisplays.count > 1 || editor.unpluggedTargetDisplayForActiveProfile != nil {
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
                            Text("· \(appState.activeSetupProfile.shortTitle)")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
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

                            Text("\(display.pixelWidth)×\(display.pixelHeight)")
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(.tertiary)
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
                .help("Route \(appState.activeSetupProfile.title) setup to \(display.localizedName)")
            }

            if let unplugged = editor.unpluggedTargetDisplayForActiveProfile {
                Label("'\(unplugged.localizedName)' unplugged", systemImage: "cable.connector.slash")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }

            Spacer()
        }
    }

    private func zoneCell(for zone: LayoutZone, in canvasSize: CGSize) -> some View {
        let isSelected = editor.selectedZone?.id == zone.id
        let isDropTarget = editor.dropTargetZoneID == zone.id
        let assignedApp = editor.assignedApp(forZone: zone.id)
        let titleHint = editor.windowTitleHint(forZone: zone.id)
        let canDeleteZone = editor.draft.zones.count > 1

        let visualInset = max(2.5, CGFloat(editor.draft.effectiveWindowGapPoints) * 0.35 + 2.0)
        let rect = CGRect(
            x: zone.rect.x * canvasSize.width,
            y: zone.rect.y * canvasSize.height,
            width: zone.rect.width * canvasSize.width,
            height: zone.rect.height * canvasSize.height
        ).insetBy(dx: visualInset, dy: visualInset)

        let widthPercent = Int(round(zone.rect.width * 100))
        let heightPercent = Int(round(zone.rect.height * 100))

        return ZStack(alignment: .topTrailing) {
            Button {
                resignTextFieldFocus()
                editor.selectZone(id: zone.id)
            } label: {
                zoneCardBody(
                    zone: zone,
                    rect: rect,
                    isSelected: isSelected,
                    isDropTarget: isDropTarget,
                    assignedApp: assignedApp,
                    titleHint: titleHint,
                    canDeleteZone: canDeleteZone,
                    widthPercent: widthPercent,
                    heightPercent: heightPercent
                )
            }
            .buttonStyle(.plain)

            // Compact floating action bar on the selected zone
            if isSelected, rect.width >= 92, rect.height >= 48 {
                selectedZoneFloatingToolbar(for: zone, canDeleteZone: canDeleteZone)
            }
        }
        .frame(width: max(0, rect.width), height: max(0, rect.height))
        .position(x: rect.midX, y: rect.midY)
        .contextMenu {
            zoneContextMenu(for: zone, assignedApp: assignedApp, canDeleteZone: canDeleteZone)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(zone.label), \(widthPercent) percent wide by \(heightPercent) percent tall, " +
            (zone.isScreenBlocked ? "screen blocked, " : "") +
            (assignedApp.map { "assigned to \($0.displayName)" } ?? "unassigned")
        )
        .accessibilityHint("Click to select this zone for splitting, resizing, blocking, assigning an app, or pressing Delete to remove.")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : [.isButton])
    }

    private func zoneCardBody(
        zone: LayoutZone,
        rect: CGRect,
        isSelected: Bool,
        isDropTarget: Bool,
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
                        isDropTarget: isDropTarget,
                        hasApp: assignedApp != nil,
                        isBlocked: zone.isScreenBlocked
                    )
                )

            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    zoneStrokeColor(isSelected: isSelected, isDropTarget: isDropTarget, isBlocked: zone.isScreenBlocked),
                    lineWidth: (isSelected || isDropTarget) ? 2.0 : 0.75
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
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text(zone.label)
                            .font(.system(size: 10))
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
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Text("\(widthPercent)%×\(heightPercent)%")
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(zone.isScreenBlocked ? Color.white.opacity(0.65) : Color.secondary)
            }
            .padding(6)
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
        let spanLength: CGFloat = divider.isVertical
            ? CGFloat(divider.spanEnd - divider.spanStart) * canvasSize.height
            : CGFloat(divider.spanEnd - divider.spanStart) * canvasSize.width

        let centerX: CGFloat = divider.isVertical
            ? CGFloat(divider.position) * canvasSize.width
            : CGFloat((divider.spanStart + divider.spanEnd) * 0.5) * canvasSize.width

        let centerY: CGFloat = divider.isVertical
            ? CGFloat((divider.spanStart + divider.spanEnd) * 0.5) * canvasSize.height
            : CGFloat(divider.position) * canvasSize.height

        return ZStack {
            Rectangle()
                .fill(Color.clear)
                .frame(
                    width: divider.isVertical ? 12 : max(20, spanLength - 10),
                    height: divider.isVertical ? max(20, spanLength - 10) : 12
                )

            Capsule(style: .continuous)
                .fill(Color.accentColor.opacity(0.65))
                .frame(
                    width: divider.isVertical ? 3 : 22,
                    height: divider.isVertical ? 22 : 3
                )
        }
        .contentShape(Rectangle())
        .position(x: centerX, y: centerY)
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named("usableCanvas"))
                .onChanged { value in
                    let normalized: Double
                    if divider.isVertical {
                        normalized = Double(value.location.x / max(1, canvasSize.width))
                    } else {
                        normalized = Double(value.location.y / max(1, canvasSize.height))
                    }
                    editor.dragInteriorDivider(
                        isVertical: divider.isVertical,
                        currentBoundary: divider.position,
                        toNormalizedPosition: normalized
                    )
                }
        )
        .help(divider.isVertical ? "Drag to resize columns" : "Drag to resize rows")
    }

    private func zoneFillColor(isSelected: Bool, isDropTarget: Bool, hasApp: Bool, isBlocked: Bool) -> Color {
        if isBlocked {
            return Color.black.opacity(isSelected ? 0.82 : 0.72)
        }
        if isDropTarget {
            return Color.accentColor.opacity(0.24)
        }
        if isSelected {
            return Color.accentColor.opacity(0.13)
        }
        if hasApp {
            return Color.primary.opacity(0.055)
        }
        return Color.primary.opacity(0.025)
    }

    private func zoneStrokeColor(isSelected: Bool, isDropTarget: Bool, isBlocked: Bool) -> Color {
        if isDropTarget || isSelected {
            return Color.accentColor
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
            HStack(spacing: 6) {
                Text("Snap")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("⌃⌥")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                QuickSnapKeys()
            }
            // Row 1: Compact Zone Controls + Running App Pills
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
                    }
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
                            Text(sc.chord)
                                .font(.system(size: 10, design: .monospaced))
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
                .help("Click to configure hotkey, window gap, and Focus schedule")

                Text("· ⇥ zone · ⌫ delete")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)

                Spacer()

                if appState.canUndoLastApply {
                    Button {
                        appState.undoLastLayoutApplication()
                    } label: {
                        Label("Undo", systemImage: "arrow.uturn.backward")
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

                Button("Preflight…") {
                    appState.beginApplyPreflightForCurrentDraft()
                }
                .controlSize(.small)
                .help("Review target display and window matches before applying")

                Button {
                    appState.applyLayoutImmediately()
                } label: {
                    Label("Apply", systemImage: "play.fill")
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: [.command])
                .help("Arrange windows immediately (⌘↩)")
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
                .buttonStyle(.borderedProminent)
                .disabled(
                    customAppName.trimmingCharacters(in: .whitespaces).isEmpty ||
                    customAppBundleID.trimmingCharacters(in: .whitespaces).isEmpty
                )
            }
        }
        .padding(10)
        .frame(width: 240)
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
                  !(window is NSPanel) else {
                return event
            }

            let isEditingText = Self.isEditingTextInput(in: window)

            // Allow Escape (keyCode 53) to exit an active text field back to the canvas so the next ⌫ deletes a zone.
            if event.keyCode == 53, isEditingText, !isAnyModalOrPopoverPresented {
                window.makeFirstResponder(nil)
                return nil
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

private struct LayoutSummarySheet: View {
    let layout: SavedLayout
    let activeProfile: SetupProfile
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let regularScreen = layout.resolvedTargetDisplay(for: .regular)
        let workScreen = layout.resolvedTargetDisplay(for: .work)

        VStack(alignment: .leading, spacing: 10) {
            Text("Layout Summary — \(layout.name)")
                .font(.headline)
            Text("Regular: \(regularScreen.localizedName) · Work: \(workScreen.localizedName)")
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
