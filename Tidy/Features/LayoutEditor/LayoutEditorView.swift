import AppKit
import SwiftUI

/// Refined native macOS canvas-first layout editor (Phases 2–6):
/// - Clean top bar: layout switcher, Regular/Work setup segmented control, per-setup screen selector, Capture, Screen Blocking
/// - Dominant realistic display preview with menu-bar strip, interactive zone cards, and direct drag handles on shared interior dividers
/// - Compact zone inspector bar (label, split L/R, split T/B, delete zone via `⌫`, block zone, fine ±5% edge nudges, presets)
/// - App assignment tray with drag-and-drop and click-to-assign
/// - Footer with Undo last apply, Quick Picker, Export/Import/Config menu, Save (`⌘S`), and Review & Apply (`⌘↩`)
struct LayoutEditorView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var isShowingAddAppPopover = false
    @State private var customAppName = ""
    @State private var customAppBundleID = ""
    @State private var keyDownMonitor: Any?

    private var editor: LayoutEditorViewModel { appState.editor }

    private var isAnyModalOrPopoverPresented: Bool {
        isShowingAddAppPopover ||
        appState.activePreflightPlan != nil ||
        appState.isShowingGuidedSetupSheet ||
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
            zoneInspectorBar
            Divider()
            assignmentTraySection
            Divider()
            footerBar
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            appState.refreshEnvironmentState()
            installKeyDownMonitorIfNeeded()
            DispatchQueue.main.async {
                resignTextFieldFocus()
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
            Text("Save your edits to ~/.config/tidy before switching layouts, or discard them.")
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

    // MARK: - Top Header Bar

    private var headerBar: some View {
        VStack(spacing: 10) {
            // Row 1: Saved layout selector + library actions + Capture + Screen Blocking
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.3.group.fill")
                        .foregroundStyle(Color.accentColor)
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
                    .frame(width: 155)
                }

                ControlGroup {
                    Button {
                        appState.createNewStarterLayout()
                    } label: {
                        Label("New", systemImage: "plus")
                    }
                    .help("New starter layout")

                    Button {
                        appState.duplicateSelectedLayout()
                    } label: {
                        Label("Duplicate", systemImage: "plus.square.on.square")
                    }
                    .help("Duplicate layout")

                    Button(role: .destructive) {
                        editor.isShowingDeleteConfirmation = true
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .help("Delete layout")
                }
                .controlSize(.small)

                unsavedStatusBadge

                Spacer()

                Button {
                    appState.captureCurrentScreenIntoDraft()
                } label: {
                    Label("Capture Screen", systemImage: "camera.viewfinder")
                }
                .controlSize(.small)
                .help("Snapshot the open windows on the target display into a gapless editable draft")

                Button {
                    appState.toggleScreenBlocking()
                } label: {
                    Label(
                        appState.isScreenBlockingActive ? "Unblock Screen" : "Block Screen",
                        systemImage: appState.isScreenBlockingActive ? "eye.fill" : "eye.slash.fill"
                    )
                }
                .controlSize(.small)
                .tint(appState.isScreenBlockingActive ? .orange : nil)
                .help("Raise or dismiss the dark privacy/focus shield on blocked zones and non-target displays")
            }

            // Row 2: Editable layout name + Regular/Work setup profile + target screen for that setup + Block other screens
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Text("Name")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField(
                        "Workspace name",
                        text: Binding(
                            get: { editor.draft.name },
                            set: { editor.updateLayoutName($0) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 165)
                    .onSubmit {
                        resignTextFieldFocus()
                    }
                }

                Divider()
                    .frame(height: 16)

                HStack(spacing: 6) {
                    Text("Setup")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Picker(
                        "Setup profile",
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
                    .frame(width: 140)
                }

                HStack(spacing: 6) {
                    Image(systemName: appState.activeSetupProfile.systemImage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker(
                        "Screen",
                        selection: Binding(
                            get: { editor.currentSetupDisplay },
                            set: { appState.selectTargetDisplayForActiveProfile($0) }
                        )
                    ) {
                        ForEach(editor.availableDisplays, id: \.self) { display in
                            Text("\(display.localizedName) (\(display.pixelWidth)×\(display.pixelHeight))")
                                .tag(display)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 220)

                    Button {
                        appState.togglePinnedScreenPreview()
                    } label: {
                        Label(
                            appState.isScreenPreviewPinned ? "Hide Screen Overlay" : "Show on Monitor",
                            systemImage: appState.isScreenPreviewPinned ? "display.trianglebadge.exclamationmark" : "display"
                        )
                    }
                    .controlSize(.small)
                    .tint(appState.isScreenPreviewPinned ? .accentColor : nil)
                    .help("Project the live zone preview directly onto the selected physical monitor")
                }

                Spacer()

                Toggle(
                    "Shield other displays",
                    isOn: Binding(
                        get: { editor.draft.effectiveScreenBlocking.blockOtherDisplays },
                        set: { editor.setBlockOtherDisplays($0) }
                    )
                )
                .toggleStyle(.checkbox)
                .font(.caption)
                .help("Black out non-target monitors when Screen Blocking or this layout is applied")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var unsavedStatusBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(editor.hasUnsavedChanges ? Color.orange : Color.green)
                .frame(width: 6, height: 6)
            Text(editor.hasUnsavedChanges ? "Edited" : "Saved")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(editor.hasUnsavedChanges ? .primary : .secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(editor.hasUnsavedChanges ? Color.orange.opacity(0.15) : Color.primary.opacity(0.06))
        )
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
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(tint)
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(tint.opacity(0.10))
    }

    // MARK: - Dominant Display Canvas + Connected Multi-Monitor Strip

    private var displayCanvasSection: some View {
        VStack(spacing: 10) {
            if editor.availableDisplays.count > 1 || editor.unpluggedTargetDisplayForActiveProfile != nil {
                connectedMonitorsStrip
            }

            GeometryReader { outer in
                let display = editor.currentSetupDisplay
                let aspect = displayAspectRatio(for: display)
                let bezelSize = fittedCanvasSize(in: outer.size, aspectRatio: aspect)
                let menuBarHeight: CGFloat = 18
                let usableSize = CGSize(width: bezelSize.width, height: max(80, bezelSize.height - menuBarHeight))

                ZStack {
                    VStack(spacing: 0) {
                        // Simulated macOS menu bar strip on the display preview
                        HStack(spacing: 6) {
                            Image(systemName: "apple.logo")
                                .font(.system(size: 9))
                            Text(display.localizedName)
                                .font(.system(size: 10, weight: .semibold))
                            Text("· \(appState.activeSetupProfile.title)")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                appState.flashZonePreviewOnPhysicalScreen(for: display)
                            } label: {
                                Label("Flash on physical screen", systemImage: "sparkles.tv")
                                    .font(.system(size: 9, weight: .medium))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                            Text("\(display.pixelWidth)×\(display.pixelHeight)")
                                .font(.system(size: 9).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: menuBarHeight)
                        .background(Color.primary.opacity(0.07))

                        // Usable display area holding gapless zones + interactive divider drag handles
                        ZStack(alignment: .topLeading) {
                            Rectangle()
                                .fill(Color.primary.opacity(0.03))

                            ForEach(editor.draft.zones) { zone in
                                zoneCell(for: zone, in: usableSize)
                            }

                            ForEach(editor.interiorDividers) { divider in
                                dividerHandle(for: divider, in: usableSize)
                            }
                        }
                        .frame(width: usableSize.width, height: usableSize.height)
                        .coordinateSpace(name: "usableCanvas")
                    }
                    .frame(width: bezelSize.width, height: bezelSize.height)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1.5)
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(14)
        .frame(minHeight: 265, maxHeight: .infinity)
    }

    private var connectedMonitorsStrip: some View {
        HStack(spacing: 10) {
            Text("CONNECTED SCREENS")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)

            ForEach(Array(editor.availableDisplays.enumerated()), id: \.element) { idx, display in
                let isTarget = (display == editor.currentSetupDisplay)
                let isShielded = !isTarget && editor.draft.effectiveScreenBlocking.blockOtherDisplays

                Button {
                    appState.selectTargetDisplayForActiveProfile(display, flashOnScreen: true)
                } label: {
                    HStack(spacing: 8) {
                        // Miniature zone map inside each connected screen card
                        ZStack(alignment: .topLeading) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(isShielded ? Color.black.opacity(0.75) : Color.primary.opacity(0.08))
                            if isTarget {
                                GeometryReader { miniProxy in
                                    ForEach(editor.draft.zones) { zone in
                                        RoundedRectangle(cornerRadius: 1.5)
                                            .fill(zone.isScreenBlocked ? Color.black.opacity(0.8) : Color.accentColor.opacity(0.45))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 1.5)
                                                    .strokeBorder(Color.white.opacity(0.6), lineWidth: 0.5)
                                            )
                                            .frame(
                                                width: max(2, zone.rect.width * miniProxy.size.width),
                                                height: max(2, zone.rect.height * miniProxy.size.height)
                                            )
                                            .position(
                                                x: (zone.rect.x + zone.rect.width * 0.5) * miniProxy.size.width,
                                                y: (zone.rect.y + zone.rect.height * 0.5) * miniProxy.size.height
                                            )
                                    }
                                }
                            } else if isShielded {
                                Image(systemName: "eye.slash.fill")
                                    .font(.system(size: 8))
                                    .foregroundStyle(.white.opacity(0.85))
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                        .frame(width: 38, height: 24)
                        .overlay(
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .strokeBorder(isTarget ? Color.accentColor : Color.primary.opacity(0.25), lineWidth: 1)
                        )

                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Text("\(idx + 1). \(display.localizedName)")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if isTarget {
                                    Text("ACTIVE")
                                        .font(.system(size: 8, weight: .bold))
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.accentColor.opacity(0.22)))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            Text("\(display.pixelWidth)×\(display.pixelHeight)")
                                .font(.system(size: 9).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isTarget ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(isTarget ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .help("Click to target \(display.localizedName) for \(appState.activeSetupProfile.title) and flash zones on that physical monitor")
            }

            if let unplugged = editor.unpluggedTargetDisplayForActiveProfile {
                HStack(spacing: 4) {
                    Image(systemName: "cable.connector.slash")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Text("Saved '\(unplugged.localizedName)' unplugged — using \(editor.currentSetupDisplay.localizedName)")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.orange.opacity(0.12)))
            }

            Spacer()
        }
    }

    private func zoneCell(for zone: LayoutZone, in canvasSize: CGSize) -> some View {
        let isSelected = editor.selectedZone?.id == zone.id
        let isDropTarget = editor.dropTargetZoneID == zone.id
        let assignedApp = editor.assignedApp(forZone: zone.id)

        let visualInset = max(3.5, CGFloat(editor.draft.effectiveWindowGapPoints) * 0.45 + 3.0)
        let rect = CGRect(
            x: zone.rect.x * canvasSize.width,
            y: zone.rect.y * canvasSize.height,
            width: zone.rect.width * canvasSize.width,
            height: zone.rect.height * canvasSize.height
        ).insetBy(dx: visualInset, dy: visualInset)

        let widthPercent = Int(round(zone.rect.width * 100))
        let heightPercent = Int(round(zone.rect.height * 100))
        let canDeleteZone = editor.draft.zones.count > 1

        return ZStack(alignment: .topTrailing) {
            Button {
                resignTextFieldFocus()
                editor.selectZone(id: zone.id)
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            zoneFillColor(
                                isSelected: isSelected,
                                isDropTarget: isDropTarget,
                                hasApp: assignedApp != nil,
                                isBlocked: zone.isScreenBlocked
                            )
                        )

                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            zoneStrokeColor(isSelected: isSelected, isDropTarget: isDropTarget, isBlocked: zone.isScreenBlocked),
                            lineWidth: (isSelected || isDropTarget) ? 2.5 : 1.0
                        )

                    VStack(spacing: 6) {
                        // Zone header badge
                        HStack(spacing: 4) {
                            if zone.isScreenBlocked {
                                Image(systemName: "eye.slash.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.9))
                            }
                            Text(zone.label)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(zone.isScreenBlocked ? .white : .primary)
                                .lineLimit(1)
                        }

                        // Assigned app pill or instructions
                        if zone.isScreenBlocked {
                            Text("Privacy / Focus Shield")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.white.opacity(0.18)))
                        } else if let assignedApp {
                            let titleHint = editor.windowTitleHint(forZone: zone.id)
                            HStack(spacing: 6) {
                                if let icon = AppIconProvider.shared.icon(forBundleIdentifier: assignedApp.bundleIdentifier) {
                                    Image(nsImage: icon)
                                        .resizable()
                                        .frame(width: 15, height: 15)
                                } else {
                                    Image(systemName: "macwindow")
                                        .font(.caption2)
                                }
                                Text(titleHint.map { "\(assignedApp.displayName) · \"\($0)\"" } ?? assignedApp.displayName)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.accentColor.opacity(0.22))
                            )
                            .draggable(assignedApp.bundleIdentifier)
                        } else {
                            Text(
                                isSelected
                                    ? (canDeleteZone ? "Click app below, drop here, or press ⌫ to delete" : "Click an app below or drop here")
                                    : "Unassigned zone"
                            )
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        }

                        Text("\(widthPercent)% × \(heightPercent)%")
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(zone.isScreenBlocked ? .white.opacity(0.70) : .secondary)
                    }
                    .padding(8)
                }
                .frame(width: max(0, rect.width), height: max(0, rect.height))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isSelected, canDeleteZone, rect.width >= 84, rect.height >= 52 {
                Button {
                    resignTextFieldFocus()
                    _ = editor.removeZone(id: zone.id)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "trash")
                            .font(.system(size: 9, weight: .semibold))
                        Text("⌫")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(zone.isScreenBlocked ? Color.white.opacity(0.92) : Color.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(zone.isScreenBlocked ? Color.white.opacity(0.16) : Color(nsColor: .controlBackgroundColor).opacity(0.88))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.5)
                    )
                }
                .buttonStyle(.plain)
                .padding(6)
                .help("Delete '\(zone.label)' (Delete / ⌫) and expand adjacent neighbor")
            }
        }
        .frame(width: max(0, rect.width), height: max(0, rect.height))
        .position(x: rect.midX, y: rect.midY)
        .contextMenu {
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
        .dropDestination(for: String.self) { items, _ in
            guard let bundleID = items.first else { return false }
            return editor.handleDroppedBundleIdentifier(bundleID, onZone: zone.id)
        } isTargeted: { targeted in
            if targeted {
                editor.dropTargetZoneID = zone.id
            } else if editor.dropTargetZoneID == zone.id {
                editor.dropTargetZoneID = nil
            }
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
            // Invisible wider hit target for fluid mouse dragging
            Rectangle()
                .fill(Color.clear)
                .frame(
                    width: divider.isVertical ? 14 : max(24, spanLength - 12),
                    height: divider.isVertical ? max(24, spanLength - 12) : 14
                )

            // Visible grip pill in the center of the shared divider
            Capsule(style: .continuous)
                .fill(Color.accentColor.opacity(0.75))
                .frame(
                    width: divider.isVertical ? 4 : 28,
                    height: divider.isVertical ? 28 : 4
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.65), lineWidth: 0.5)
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
        .help(divider.isVertical ? "Drag left or right to resize adjacent zones" : "Drag up or down to resize adjacent zones")
    }

    private func zoneFillColor(isSelected: Bool, isDropTarget: Bool, hasApp: Bool, isBlocked: Bool) -> Color {
        if isBlocked {
            return Color.black.opacity(isSelected ? 0.82 : 0.72)
        }
        if isDropTarget {
            return Color.accentColor.opacity(0.28)
        }
        if isSelected {
            return Color.accentColor.opacity(0.16)
        }
        if hasApp {
            return Color.primary.opacity(0.07)
        }
        return Color.primary.opacity(0.035)
    }

    private func zoneStrokeColor(isSelected: Bool, isDropTarget: Bool, isBlocked: Bool) -> Color {
        if isDropTarget || isSelected {
            return Color.accentColor
        }
        if isBlocked {
            return Color.primary.opacity(0.45)
        }
        return Color.primary.opacity(0.20)
    }

    private func displayAspectRatio(for display: DisplayReference) -> CGFloat {
        guard display.pixelHeight > 0 else { return 16.0 / 10.0 }
        return max(1.15, min(2.45, CGFloat(display.pixelWidth) / CGFloat(display.pixelHeight)))
    }

    private func fittedCanvasSize(in available: CGSize, aspectRatio: CGFloat) -> CGSize {
        let safeW = max(160, available.width)
        let safeH = max(140, available.height)
        let widthLimitedHeight = safeW / aspectRatio
        if widthLimitedHeight <= safeH {
            return CGSize(width: safeW, height: widthLimitedHeight)
        } else {
            return CGSize(width: safeH * aspectRatio, height: safeH)
        }
    }

    // MARK: - Zone Inspector Bar

    private var zoneInspectorBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                if let selected = editor.selectedZone {
                    HStack(spacing: 5) {
                        Text("Zone")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        TextField(
                            "Zone label",
                            text: Binding(
                                get: { selected.label },
                                set: { editor.updateSelectedZoneLabel($0) }
                            )
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.weight(.medium))
                        .frame(width: 105)
                        .onSubmit {
                            resignTextFieldFocus()
                        }
                    }
                }

                ControlGroup {
                    Button {
                        resignTextFieldFocus()
                        editor.addZone()
                    } label: {
                        Label("Add", systemImage: "plus.rectangle")
                    }
                    .help("Split the selected zone along its longer side")

                    Button {
                        resignTextFieldFocus()
                        editor.splitSelectedZone(axis: .vertical)
                    } label: {
                        Label("Split L/R", systemImage: "rectangle.split.2x1")
                    }
                    .disabled(editor.selectedZone == nil)

                    Button {
                        resignTextFieldFocus()
                        editor.splitSelectedZone(axis: .horizontal)
                    } label: {
                        Label("Split T/B", systemImage: "rectangle.split.1x2")
                    }
                    .disabled(editor.selectedZone == nil)

                    Button(role: .destructive) {
                        resignTextFieldFocus()
                        editor.removeSelectedZone()
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .disabled(editor.draft.zones.count <= 1)
                    .help("Delete selected zone (Delete / ⌫) and expand adjacent neighbor")
                }
                .controlSize(.small)

                if let selected = editor.selectedZone {
                    Button {
                        editor.toggleSelectedZoneScreenBlocked()
                    } label: {
                        Label(
                            selected.isScreenBlocked ? "Unblock Zone" : "Shield Zone",
                            systemImage: selected.isScreenBlocked ? "eye" : "eye.slash"
                        )
                    }
                    .controlSize(.small)
                    .help("Cover this zone with a dark privacy/focus shield when Screen Blocking is active")
                }

                Button {
                    editor.rotateZoneAppsClockwise()
                } label: {
                    Label("Rotate Apps", systemImage: "arrow.triangle.2.circlepath")
                }
                .controlSize(.small)
                .disabled(editor.draft.assignments.isEmpty || editor.draft.zones.count < 2)
                .help("Rotate assigned apps clockwise across zones (or drag one zone's app pill onto another zone to swap)")

                Spacer()

                Menu {
                    Section("Bind to macOS Focus Mode") {
                        ForEach(FocusModeKind.allCases) { mode in
                            Button {
                                editor.setFocusModeBinding(mode)
                            } label: {
                                HStack {
                                    Label(mode.title, systemImage: mode.systemImage)
                                    if (editor.draft.focusSchedule?.focusMode ?? .none) == mode {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }

                    Section("Time-of-Day Window") {
                        Button("No Time Schedule") {
                            editor.setScheduledHours(start: nil, end: nil)
                        }
                        Button("Morning / Workday (09:00–17:00)") {
                            editor.setScheduledHours(start: 9, end: 17)
                        }
                        Button("Afternoon Deep Block (13:00–18:00)") {
                            editor.setScheduledHours(start: 13, end: 18)
                        }
                        Button("Evening / Wind Down (18:00–23:00)") {
                            editor.setScheduledHours(start: 18, end: 23)
                        }
                        Button("Late Night Coding (21:00–03:00)") {
                            editor.setScheduledHours(start: 21, end: 3)
                        }
                    }

                    Divider()

                    Toggle(
                        "Auto-Shield Other Screens on Focus",
                        isOn: Binding(
                            get: { editor.draft.focusSchedule?.autoShieldOnFocus ?? false },
                            set: { editor.setAutoShieldOnFocus($0) }
                        )
                    )
                } label: {
                    Label(
                        editor.draft.focusSchedule?.badgeSummary ?? "Focus & Time",
                        systemImage: editor.draft.focusSchedule?.focusMode.systemImage ?? "clock.badge.checkmark"
                    )
                }
                .controlSize(.small)
                .help("Bind this workspace to a macOS Focus Mode or Time-of-Day schedule")

                Menu {
                    ForEach([0.0, 6.0, 10.0, 14.0], id: \.self) { gap in
                        Button {
                            editor.setWindowGapPoints(gap)
                        } label: {
                            HStack {
                                Text(gap == 0 ? "0pt (Edge-to-Edge)" : "\(Int(gap))pt Breathing Gap")
                                if abs(editor.draft.effectiveWindowGapPoints - gap) < 0.5 {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Label("Gap: \(Int(editor.draft.effectiveWindowGapPoints))pt", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .controlSize(.small)
                .help("Configure outer screen margins and inter-window breathing padding (0–14pt)")

                Menu {
                    ForEach(LayoutPreset.allCases) { preset in
                        Button(preset.title) {
                            editor.applyPreset(preset)
                        }
                    }
                } label: {
                    Label("Presets", systemImage: "square.grid.2x2")
                }
                .controlSize(.small)
            }

            if !editor.adjustableEdgesForSelectedZone.isEmpty {
                HStack(spacing: 12) {
                    Text("Adjust shared divider:")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)

                    ForEach(editor.adjustableEdgesForSelectedZone) { edge in
                        HStack(spacing: 4) {
                            Text(edge.title)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Button("−5%") {
                                editor.nudgeSelectedZoneEdge(edge, delta: -0.05)
                            }
                            .controlSize(.mini)
                            Button("+5%") {
                                editor.nudgeSelectedZoneEdge(edge, delta: 0.05)
                            }
                            .controlSize(.mini)
                        }
                    }
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }

    // MARK: - App Assignment Tray

    private var assignmentTraySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("APP ASSIGNMENTS")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)

                if let selected = editor.selectedZone {
                    Text("· Target: \(selected.label) (click an app or drag onto any zone)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if let selected = editor.selectedZone,
                   editor.assignedApp(forZone: selected.id) != nil {
                    HStack(spacing: 4) {
                        Text("Window/Repo:")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        TextField(
                            "title hint (e.g. door)",
                            text: Binding(
                                get: { editor.windowTitleHint(forZone: selected.id) ?? "" },
                                set: { editor.updateSelectedZoneWindowTitleHint($0) }
                            )
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.caption2)
                        .frame(width: 110)
                        .onSubmit {
                            resignTextFieldFocus()
                        }
                        .help("Optional window title / repo substring hint to disambiguate multiple windows of the same app")

                        Text("Launch:")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        TextField(
                            "~/path or URL",
                            text: Binding(
                                get: { editor.launchTarget(forZone: selected.id) ?? "" },
                                set: { editor.updateSelectedZoneLaunchTarget($0) }
                            )
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.caption2)
                        .frame(width: 115)
                        .onSubmit {
                            resignTextFieldFocus()
                        }
                        .help("Optional folder path or URL opened when clicking 'Launch Missing Apps' in preflight")
                    }

                    Button("Clear zone") {
                        editor.clearAssignmentInSelectedZone()
                    }
                    .controlSize(.small)
                }

                Button {
                    editor.refreshRunningAppsIntoTray()
                } label: {
                    Label("Refresh Apps", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .help("Discover running apps on demand")

                Button("Add App…") {
                    isShowingAddAppPopover = true
                }
                .controlSize(.small)
                .popover(isPresented: $isShowingAddAppPopover) {
                    addAppPopover
                }
            }

            if editor.trayApps.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "app.dashed")
                        .foregroundStyle(.secondary)
                    Text("No running apps in tray yet. Open apps and click Refresh Apps, or add one manually. You can still save zones now.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Load Apps") {
                        editor.refreshRunningAppsIntoTray()
                    }
                    .controlSize(.small)
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(editor.trayApps, id: \.bundleIdentifier) { app in
                            appChip(for: app)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func appChip(for app: AssignedApp) -> some View {
        let assignedZone = editor.assignedZone(forApp: app.bundleIdentifier)
        let isAssignedToSelected = assignedZone?.id != nil && assignedZone?.id == editor.selectedZone?.id

        return HStack(spacing: 6) {
            Button {
                editor.assignAppToSelectedZone(app)
            } label: {
                HStack(spacing: 6) {
                    if let icon = AppIconProvider.shared.icon(forBundleIdentifier: app.bundleIdentifier) {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 14, height: 14)
                    } else {
                        Image(systemName: assignedZone != nil ? "checkmark.circle.fill" : "app")
                            .font(.caption)
                            .foregroundStyle(assignedZone != nil ? Color.accentColor : .secondary)
                    }

                    Text(app.displayName)
                        .font(.caption.weight(.medium))

                    Text(assignedZone.map { "→ \($0.label)" } ?? "Unassigned")
                        .font(.caption2)
                        .foregroundStyle(assignedZone != nil ? .primary : .secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule(style: .continuous)
                                .fill(assignedZone != nil ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                        )
                }
            }
            .buttonStyle(.plain)
            .help("Click to assign \(app.displayName) to the selected zone, or drag onto any zone")

            if assignedZone != nil {
                Button {
                    editor.unassignApp(bundleIdentifier: app.bundleIdentifier)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Unassign \(app.displayName)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isAssignedToSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isAssignedToSelected ? Color.accentColor : Color.primary.opacity(0.12),
                    lineWidth: 1
                )
        )
        .draggable(app.bundleIdentifier)
    }

    private var addAppPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Add app to tray")
                .font(.headline)
            TextField("App name (e.g. Xcode)", text: $customAppName)
                .textFieldStyle(.roundedBorder)
            TextField("Bundle ID (e.g. com.apple.dt.Xcode)", text: $customAppBundleID)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") {
                    isShowingAddAppPopover = false
                }
                Button("Add & Assign") {
                    editor.addCustomAppToTray(
                        displayName: customAppName,
                        bundleIdentifier: customAppBundleID
                    )
                    customAppName = ""
                    customAppBundleID = ""
                    isShowingAddAppPopover = false
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    customAppName.trimmingCharacters(in: .whitespaces).isEmpty ||
                    customAppBundleID.trimmingCharacters(in: .whitespaces).isEmpty
                )
            }
        }
        .padding(12)
        .frame(width: 280)
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        HStack(spacing: 10) {
            Menu {
                Button {
                    appState.openGuidedSetup()
                } label: {
                    Label("Guided First-Run Setup…", systemImage: "sparkles")
                }

                Button {
                    appState.isShowingQuickPickerSheet = true
                } label: {
                    Label("Quick Placement Picker…", systemImage: "command")
                }

                Divider()

                Button {
                    appState.exportCurrentLayoutInteractive()
                } label: {
                    Label("Export Layout File…", systemImage: "square.and.arrow.up")
                }

                Button {
                    appState.importLayoutInteractive()
                } label: {
                    Label("Import Layout File…", systemImage: "square.and.arrow.down")
                }

                Divider()

                Button {
                    appState.revealConfigFolderInFinder()
                } label: {
                    Label("Reveal ~/.config/tidy in Finder", systemImage: "folder")
                }

                Button {
                    appState.refreshFromConfigOnDisk()
                } label: {
                    Label("Reload Config from Disk", systemImage: "arrow.clockwise")
                }
            } label: {
                Label("Config & Tools", systemImage: "gearshape")
            }
            .controlSize(.small)

            HStack(spacing: 4) {
                Text("Hotkey:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField(
                    "opt+cmd+1",
                    text: Binding(
                        get: { editor.draft.shortcut?.chord ?? "" },
                        set: { editor.updateShortcutChord($0) }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(.caption.monospaced())
                .frame(width: 96)
                .onSubmit {
                    resignTextFieldFocus()
                }
                .accessibilityLabel("Layout shortcut")
            }

            if appState.canUndoLastApply {
                Button {
                    appState.undoLastLayoutApplication()
                } label: {
                    Label("Undo Apply", systemImage: "arrow.uturn.backward")
                }
                .controlSize(.small)
                .help("Restore window positions captured before the most recent layout application")
            }

            if editor.hasUnsavedChanges {
                Button("Revert") {
                    editor.revertUnsavedChanges()
                }
                .controlSize(.small)
            }

            Spacer()

            Button("Save") {
                appState.saveCurrentDraft()
            }
            .keyboardShortcut("s", modifiers: [.command])

            Button("Preflight…") {
                appState.beginApplyPreflightForCurrentDraft()
            }
            .help("Inspect target display, missing apps, and choose among multiple windows before applying")

            Button {
                appState.applyLayoutImmediately()
            } label: {
                Label("Apply Now", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: [.command])
            .help("Arrange assigned app windows on the target screen immediately (with 1-click Undo)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: - Keyboard Focus & Delete-Zone Shortcut Handling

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

        VStack(alignment: .leading, spacing: 12) {
            Text("Layout summary — \(layout.name)")
                .font(.headline)
            Text("Regular screen: \(regularScreen.localizedName) · Work screen: \(workScreen.localizedName)")
                .font(.caption)
                .foregroundStyle(.secondary)

            Divider()

            ForEach(layout.zones) { zone in
                let app = ZonePartitionEngine.assignedApp(forZone: zone.id, in: layout)
                HStack {
                    Text(zone.label)
                        .font(.subheadline.weight(.medium))
                        .frame(width: 120, alignment: .leading)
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
        .padding(16)
        .frame(width: 460)
    }
}
