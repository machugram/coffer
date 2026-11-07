import SwiftUI

/// Canvas-first layout editor with:
/// - Regular vs Work setup profile screen routing
/// - Capture from screen (snapshots live windows into a gapless editable draft)
/// - Screen Blocking (per-zone shield + secondary-display shield)
/// - Gapless zone tools + drag/click app assignment + `~/.config/tidy` persistence
struct LayoutEditorView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var isShowingAddAppPopover = false
    @State private var customAppName = ""
    @State private var customAppBundleID = ""

    private var editor: LayoutEditorViewModel { appState.editor }

    var body: some View {
        VStack(spacing: 0) {
            AccessibilityPermissionBannerView(
                isTrusted: appState.isAccessibilityTrusted,
                onPromptPermission: { appState.promptForAccessibilityPermission() },
                onOpenSettings: { appState.openAccessibilitySettings() },
                onRefreshStatus: { appState.refreshPermissionStatus() }
            )
            headerBar
            banners
            Divider()
            displayCanvasSection
            Divider()
            zoneToolbar
            Divider()
            assignmentTraySection
            Divider()
            footerBar
        }
        .background(.background)
        .onAppear {
            appState.refreshEnvironmentState()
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
        .sheet(isPresented: Bindable(editor).isShowingPreviewSheet) {
            LayoutPreviewSheet(layout: editor.draft, activeProfile: appState.activeSetupProfile)
        }
    }

    // MARK: - Header (Saved layouts, Regular vs Work setup, Target screen, Capture, Screen Blocking)

    private var headerBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Picker(
                    "Saved layout",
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
                .frame(width: 145)
                .help("Switch saved layout")

                Button("New") {
                    appState.createNewStarterLayout()
                }
                .help("Create a new starter layout")

                Button("Duplicate") {
                    appState.duplicateSelectedLayout()
                }
                .help("Duplicate current layout")

                Button("Delete", role: .destructive) {
                    editor.isShowingDeleteConfirmation = true
                }
                .help("Delete current layout")

                Spacer()

                unsavedStatusBadge

                Button {
                    appState.captureCurrentScreenIntoDraft()
                } label: {
                    Label("Capture screen", systemImage: "camera.viewfinder")
                }
                .help("Snapshot open windows on the target screen into a gapless editable draft")

                Button {
                    appState.toggleScreenBlocking()
                } label: {
                    Label(
                        appState.isScreenBlockingActive ? "Unblock" : "Block screen",
                        systemImage: appState.isScreenBlockingActive ? "eye.fill" : "eye.slash.fill"
                    )
                }
                .help("Shield blocked zones and/or other screens during focus or screen sharing")
            }

            HStack(spacing: 10) {
                TextField(
                    "Layout name",
                    text: Binding(
                        get: { editor.draft.name },
                        set: { editor.updateLayoutName($0) }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(.headline)
                .frame(maxWidth: 170)
                .accessibilityLabel("Layout name")

                Picker(
                    "Setup profile",
                    selection: Binding(
                        get: { appState.activeSetupProfile },
                        set: { appState.setActiveSetupProfile($0) }
                    )
                ) {
                    ForEach(SetupProfile.allCases) { profile in
                        Label(profile.shortTitle, systemImage: profile.systemImage)
                            .tag(profile)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 155)
                .help("Choose whether you are assigning the screen for your Regular or Work setup")

                Picker(
                    "Screen for \(appState.activeSetupProfile.shortTitle)",
                    selection: Binding(
                        get: { editor.currentSetupDisplay },
                        set: { editor.updateTargetDisplayForActiveProfile($0) }
                    )
                ) {
                    ForEach(editor.availableDisplays, id: \.self) { display in
                        Text("\(display.localizedName) (\(display.pixelWidth)×\(display.pixelHeight))")
                            .tag(display)
                    }
                }
                .frame(maxWidth: 230)
                .accessibilityLabel("Target display for \(appState.activeSetupProfile.title)")
                .help("Target display when in \(appState.activeSetupProfile.title)")

                Toggle(
                    "Block other screens",
                    isOn: Binding(
                        get: { editor.draft.effectiveScreenBlocking.blockOtherDisplays },
                        set: { editor.setBlockOtherDisplays($0) }
                    )
                )
                .toggleStyle(.checkbox)
                .font(.caption)
                .help("When Screen Blocking is active, black out connected displays other than the target screen")

                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var unsavedStatusBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(editor.hasUnsavedChanges ? Color.orange : Color.green)
                .frame(width: 7, height: 7)
            Text(editor.hasUnsavedChanges ? "Unsaved" : "Saved")
                .font(.caption.weight(.medium))
                .foregroundStyle(editor.hasUnsavedChanges ? .primary : .secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(editor.hasUnsavedChanges ? Color.orange.opacity(0.14) : Color.primary.opacity(0.06))
        )
        .accessibilityLabel(editor.hasUnsavedChanges ? "Unsaved changes" : "All changes saved")
    }

    @ViewBuilder
    private var banners: some View {
        if let diag = appState.configDiagnosticMessage {
            bannerRow(text: diag, tint: .orange, onDismiss: { appState.configDiagnosticMessage = nil })
        }
        if let err = editor.errorBanner {
            bannerRow(text: err, tint: .red, onDismiss: { editor.errorBanner = nil })
        } else if let status = editor.statusBanner {
            bannerRow(text: status, tint: .accentColor, onDismiss: { editor.statusBanner = nil })
        }
    }

    private func bannerRow(text: String, tint: Color, onDismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(text)
                .font(.caption)
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Dismiss") {
                onDismiss()
            }
            .buttonStyle(.plain)
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(tint.opacity(0.08))
    }

    // MARK: - Dominant display canvas

    private var displayCanvasSection: some View {
        GeometryReader { outer in
            let aspect = displayAspectRatio(for: editor.currentSetupDisplay)
            let canvasSize = fittedCanvasSize(in: outer.size, aspectRatio: aspect)

            ZStack {
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)

                    ForEach(editor.draft.zones) { zone in
                        zoneCell(for: zone, in: canvasSize)
                    }
                }
                .frame(width: canvasSize.width, height: canvasSize.height)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(12)
        .frame(minHeight: 230, maxHeight: .infinity)
    }

    private func zoneCell(for zone: LayoutZone, in canvasSize: CGSize) -> some View {
        let isSelected = editor.selectedZone?.id == zone.id
        let isDropTarget = editor.dropTargetZoneID == zone.id
        let assignedApp = editor.assignedApp(forZone: zone.id)

        let rect = CGRect(
            x: zone.rect.x * canvasSize.width,
            y: zone.rect.y * canvasSize.height,
            width: zone.rect.width * canvasSize.width,
            height: zone.rect.height * canvasSize.height
        ).insetBy(dx: 3, dy: 3)

        let widthPercent = Int(round(zone.rect.width * 100))
        let heightPercent = Int(round(zone.rect.height * 100))

        return Button {
            editor.selectZone(id: zone.id)
        } label: {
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
                        lineWidth: (isSelected || isDropTarget) ? 2.5 : 1.0
                    )

                VStack(spacing: 5) {
                    HStack(spacing: 4) {
                        if zone.isScreenBlocked {
                            Image(systemName: "eye.slash.fill")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        Text(zone.label)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(zone.isScreenBlocked ? .white : .primary)
                            .lineLimit(1)
                    }

                    Text("\(widthPercent)% × \(heightPercent)%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(zone.isScreenBlocked ? .white.opacity(0.75) : .secondary)

                    if zone.isScreenBlocked {
                        Text("Screen-blocked zone")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.white.opacity(0.16)))
                    } else if let assignedApp {
                        HStack(spacing: 4) {
                            Image(systemName: "app.fill")
                                .font(.caption2)
                            Text(assignedApp.displayName)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.accentColor.opacity(0.20))
                        )
                    } else {
                        Text(isSelected ? "Click an app below or drop here" : "Unassigned")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .padding(6)
            }
            .frame(width: max(0, rect.width), height: max(0, rect.height))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .position(x: rect.midX, y: rect.midY)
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
        .accessibilityHint("Click to select this zone for splitting, resizing, blocking, or assigning an app.")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : [.isButton])
    }

    private func zoneFillColor(isSelected: Bool, isDropTarget: Bool, hasApp: Bool, isBlocked: Bool) -> Color {
        if isBlocked {
            return Color.black.opacity(isSelected ? 0.78 : 0.68)
        }
        if isDropTarget {
            return Color.accentColor.opacity(0.26)
        }
        if isSelected {
            return Color.accentColor.opacity(0.16)
        }
        if hasApp {
            return Color.primary.opacity(0.07)
        }
        return Color.primary.opacity(0.03)
    }

    private func zoneStrokeColor(isSelected: Bool, isDropTarget: Bool, isBlocked: Bool) -> Color {
        if isDropTarget || isSelected {
            return Color.accentColor
        }
        if isBlocked {
            return Color.primary.opacity(0.45)
        }
        return Color.primary.opacity(0.22)
    }

    private func displayAspectRatio(for display: DisplayReference) -> CGFloat {
        guard display.pixelHeight > 0 else { return 16.0 / 10.0 }
        return max(1.1, min(2.6, CGFloat(display.pixelWidth) / CGFloat(display.pixelHeight)))
    }

    private func fittedCanvasSize(in available: CGSize, aspectRatio: CGFloat) -> CGSize {
        let safeW = max(120, available.width)
        let safeH = max(120, available.height)
        let widthLimitedHeight = safeW / aspectRatio
        if widthLimitedHeight <= safeH {
            return CGSize(width: safeW, height: widthLimitedHeight)
        } else {
            return CGSize(width: safeH * aspectRatio, height: safeH)
        }
    }

    // MARK: - Zone tools (near the canvas)

    private var zoneToolbar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let selected = editor.selectedZone {
                    TextField(
                        "Zone label",
                        text: Binding(
                            get: { selected.label },
                            set: { editor.updateSelectedZoneLabel($0) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                    .accessibilityLabel("Selected zone label")
                }

                Button {
                    editor.addZone()
                } label: {
                    Label("Add zone", systemImage: "plus.rectangle")
                }
                .help("Split the selected zone along its longer side")

                Button {
                    editor.splitSelectedZone(axis: .vertical)
                } label: {
                    Label("Split L/R", systemImage: "rectangle.split.2x1")
                }
                .disabled(editor.selectedZone == nil)

                Button {
                    editor.splitSelectedZone(axis: .horizontal)
                } label: {
                    Label("Split T/B", systemImage: "rectangle.split.1x2")
                }
                .disabled(editor.selectedZone == nil)

                if let selected = editor.selectedZone {
                    Button {
                        editor.toggleSelectedZoneScreenBlocked()
                    } label: {
                        Label(
                            selected.isScreenBlocked ? "Unblock zone" : "Block zone",
                            systemImage: selected.isScreenBlocked ? "eye" : "eye.slash"
                        )
                    }
                    .help("Mark this zone to be blacked out when Screen Blocking is turned on")
                }

                Button(role: .destructive) {
                    editor.removeSelectedZone()
                } label: {
                    Label("Remove", systemImage: "minus.rectangle")
                }
                .disabled(editor.draft.zones.count <= 1)
                .help("Remove selected zone and expand adjacent neighbor")

                Spacer()

                Menu {
                    ForEach(LayoutPreset.allCases) { preset in
                        Button(preset.title) {
                            editor.applyPreset(preset)
                        }
                    }
                } label: {
                    Label("Reset", systemImage: "arrow.counterclockwise")
                }
                .help("Reset zones to a gapless preset")
            }

            if !editor.adjustableEdgesForSelectedZone.isEmpty {
                HStack(spacing: 10) {
                    Text("Resize shared edge:")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    ForEach(editor.adjustableEdgesForSelectedZone) { edge in
                        HStack(spacing: 3) {
                            Text(edge.title)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Button("-5%") {
                                editor.nudgeSelectedZoneEdge(edge, delta: -0.05)
                            }
                            .controlSize(.mini)
                            .accessibilityLabel("Move \(edge.title) minus 5 percent")
                            Button("+5%") {
                                editor.nudgeSelectedZoneEdge(edge, delta: 0.05)
                            }
                            .controlSize(.mini)
                            .accessibilityLabel("Move \(edge.title) plus 5 percent")
                        }
                    }
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - App assignment tray (drag and non-drag)

    private var assignmentTraySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("App assignments")
                    .font(.subheadline.weight(.semibold))

                if let selected = editor.selectedZone {
                    Text("Selected zone: \(selected.label) — click an app or drag onto any zone")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if let selected = editor.selectedZone,
                   editor.assignedApp(forZone: selected.id) != nil {
                    Button("Clear zone") {
                        editor.clearAssignmentInSelectedZone()
                    }
                    .controlSize(.small)
                }

                Button {
                    editor.refreshRunningAppsIntoTray()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .controlSize(.small)
                .help("Refresh running apps (on demand)")

                Button("Add app…") {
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
                    Text("No running apps in the tray yet. Open apps on your Mac and click Refresh, or add one manually. You can still save zones now.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Load running apps") {
                        editor.refreshRunningAppsIntoTray()
                    }
                    .controlSize(.small)
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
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
        .padding(.horizontal, 12)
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
                    Image(systemName: assignedZone != nil ? "checkmark.circle.fill" : "app")
                        .font(.caption)
                        .foregroundStyle(assignedZone != nil ? Color.accentColor : .secondary)

                    Text(app.displayName)
                        .font(.caption.weight(.medium))

                    Text(assignedZone.map { "→ \($0.label)" } ?? "Unassigned")
                        .font(.caption2)
                        .foregroundStyle(assignedZone != nil ? .primary : .secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            Capsule(style: .continuous)
                                .fill(assignedZone != nil ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                        )
                }
            }
            .buttonStyle(.plain)
            .help("Click to assign \(app.displayName) to the selected zone, or drag onto any zone")
            .accessibilityLabel(
                "\(app.displayName), " +
                (assignedZone.map { "assigned to \($0.label)" } ?? "unassigned")
            )
            .accessibilityHint("Click to assign to the selected zone.")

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
                .accessibilityLabel("Unassign \(app.displayName)")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isAssignedToSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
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

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 10) {
            Button("Reload disk") {
                appState.refreshFromConfigOnDisk()
            }
            .help("Reload ~/.config/tidy from disk")

            if editor.hasUnsavedChanges {
                Button("Revert") {
                    editor.revertUnsavedChanges()
                }
                .help("Discard unsaved edits")
            }

            HStack(spacing: 4) {
                Text("Shortcut:")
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
                .frame(width: 95)
                .accessibilityLabel("Layout shortcut")
            }

            Text(appState.configRootURL.path)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help("System config folder")

            Spacer()

            Button("Close") {
                appState.closeEditor()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            Button("Preview layout") {
                editor.isShowingPreviewSheet = true
            }
            .help("Inspect setup screens, zones, and assignments before applying")

            Button("Save layout") {
                appState.saveCurrentDraft()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("s", modifiers: [.command])
        }
        .padding(12)
    }
}

private struct LayoutPreviewSheet: View {
    let layout: SavedLayout
    let activeProfile: SetupProfile
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let regularScreen = layout.resolvedTargetDisplay(for: .regular)
        let workScreen = layout.resolvedTargetDisplay(for: .work)

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Layout preview — \(layout.name)")
                        .font(.headline)
                    Text("Regular setup screen: \(regularScreen.localizedName) · Work setup screen: \(workScreen.localizedName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if layout.effectiveScreenBlocking.blockOtherDisplays || !layout.blockedZones.isEmpty {
                        Text(
                            "Screen blocking: " +
                            (layout.effectiveScreenBlocking.blockOtherDisplays ? "blocks non-target displays; " : "") +
                            "\(layout.blockedZones.count) blocked zone(s)"
                        )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let shortcut = layout.shortcut {
                    Text(shortcut.chord)
                        .font(.caption.monospaced())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            }

            Divider()

            ForEach(layout.zones) { zone in
                let app = ZonePartitionEngine.assignedApp(forZone: zone.id, in: layout)
                HStack {
                    HStack(spacing: 4) {
                        if zone.isScreenBlocked {
                            Image(systemName: "eye.slash.fill")
                                .font(.caption2)
                        }
                        Text(zone.label)
                            .font(.subheadline.weight(.medium))
                    }
                    .frame(width: 130, alignment: .leading)

                    Text("\(Int(round(zone.rect.width * 100)))% × \(Int(round(zone.rect.height * 100)))% at (\(Int(round(zone.rect.x * 100)))%, \(Int(round(zone.rect.y * 100)))%)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(
                        zone.isScreenBlocked
                            ? "Screen-blocked"
                            : (app.map { "\($0.displayName) (\($0.bundleIdentifier))" } ?? "Unassigned")
                    )
                    .font(.caption)
                    .foregroundStyle((app != nil || zone.isScreenBlocked) ? .primary : .tertiary)
                }
            }

            Divider()

            HStack {
                Text("Active setup: \(activeProfile.title). Full apply preflight & undo land in Phase 4.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 520)
    }
}
