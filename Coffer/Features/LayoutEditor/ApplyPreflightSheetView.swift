import SwiftUI

/// Modal preflight sheet shown before any saved layout moves windows.
/// Surfaces target display, missing apps, ambiguous multi-window apps (requiring explicit selection),
/// display fallback picker if the target display is disconnected, and soft-focus / screen-blocking summary.
struct ApplyPreflightSheetView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let plan = appState.activePreflightPlan {
            VStack(alignment: .leading, spacing: 14) {
                header(for: plan)

                Divider()

                if plan.resolvedDisplay == nil {
                    displayFallbackCallout(for: plan)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(plan.items) { item in
                            zoneRow(item: item, layout: plan.layout)
                        }
                    }
                }
                .frame(maxHeight: 260)

                Divider()

                optionsRow(for: plan)

                footer(for: plan)
            }
            .padding(14)
            .frame(width: 480)
        }
    }

    private func header(for plan: LayoutApplyPreflightPlan) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.shield.fill")
                        .foregroundStyle(Color.accentColor)
                    Text("Review layout before applying — \(plan.layout.name)")
                        .font(.title3.weight(.semibold))
                }
                Text(
                    "Target screen: " +
                    (plan.effectiveDisplay?.reference.localizedName ?? "\(plan.desiredDisplay.localizedName) (disconnected)") +
                    (plan.resolvedDisplayMatchMethod == .role
                        ? " · matched by position (\(plan.desiredDisplay.role?.displayLabel ?? "role"))"
                        : "")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            statusPills(for: plan)
        }
    }

    private func statusPills(for plan: LayoutApplyPreflightPlan) -> some View {
        HStack(spacing: 6) {
            pill("\(plan.plannedMoveCount) ready", tint: .green)
            if !plan.missingApps.isEmpty {
                pill("\(plan.missingApps.count) missing", tint: .orange)
            }
            if !plan.unresolvedAmbiguousApps.isEmpty {
                pill("\(plan.unresolvedAmbiguousApps.count) need choice", tint: .yellow)
            }
        }
    }

    private func pill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.16)))
            .foregroundStyle(tint)
    }

    private func displayFallbackCallout(for plan: LayoutApplyPreflightPlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "display.trianglebadge.exclamationmark")
                    .foregroundStyle(.orange)
                let roleNote = plan.desiredDisplay.role.map { " (\($0.displayLabel))" } ?? ""
                Text("Target display '\(plan.desiredDisplay.localizedName)'\(roleNote) is not connected.")
                    .font(.caption.weight(.semibold))
            }

            HStack(spacing: 10) {
                Text("Apply on connected display:")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker(
                    "Fallback display",
                    selection: Binding(
                        get: { plan.userSelectedFallbackDisplay ?? plan.fallbackDisplayChoices.first },
                        set: { chosen in
                            if let chosen {
                                appState.updatePreflightFallbackDisplay(chosen)
                            }
                        }
                    )
                ) {
                    ForEach(plan.fallbackDisplayChoices) { display in
                        Text("\(display.reference.localizedName) (\(display.reference.pixelWidth)×\(display.reference.pixelHeight))")
                            .tag(Optional(display))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 260)

                Toggle(
                    "Remember for this workspace",
                    isOn: Binding(
                        get: { plan.rememberFallbackChoice },
                        set: { appState.setPreflightRememberFallback($0) }
                    )
                )
                .toggleStyle(.checkbox)
                .font(.caption)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.orange.opacity(0.10))
        )
    }

    private func zoneRow(item: ZonePreflightItem, layout: SavedLayout) -> some View {
        HStack(spacing: 10) {
            LayoutWireframeThumbnail(
                zones: layout.zones,
                assignedZoneIDs: Set(layout.assignments.map(\.zoneID)),
                highlightedZoneID: item.zone.id
            )
            .frame(width: 28, height: 19)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.zone.label)
                    .font(.subheadline.weight(.semibold))
                Text("\(Int(round(item.zone.rect.width * 100)))% × \(Int(round(item.zone.rect.height * 100)))%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(width: 100, alignment: .leading)

            Spacer()

            switch item.status {
            case .unassigned:
                Label("Unassigned — no window will move here", systemImage: "minus.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)

            case .screenBlocked:
                Label("Screen-blocked zone (privacy/focus shield)", systemImage: "eye.slash.fill")
                    .font(.caption)
                    .foregroundStyle(.primary)

            case .matched(let window, let rect):
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityLabel("Ready")
                    Text("\(window.appDisplayName) · \(Int(rect.width))×\(Int(rect.height))")
                        .font(.caption.monospacedDigit())
                }
                .help("Target origin (\(Int(rect.minX)), \(Int(rect.minY)))")

            case .missingAppOrWindow(let app):
                let launchTarget = ZonePartitionEngine.assignment(forZone: item.zone.id, in: appState.activePreflightPlan?.layout ?? .starterTwoColumn())?.launchTarget
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .accessibilityLabel("Warning")
                    Text(
                        launchTarget.map { "\(app.displayName) not open (target: \($0))" }
                        ?? "\(app.displayName) is not running or has no open window"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

            case .ambiguous(let app, let candidates, let selectedID, _):
                HStack(spacing: 8) {
                    Image(systemName: "questionmark.circle.fill")
                        .foregroundStyle(.orange)
                        .accessibilityLabel("Needs a choice")
                    Text("\(app.displayName) (\(candidates.count) windows):")
                        .font(.caption.weight(.medium))

                    Picker(
                        "Choose window",
                        selection: Binding(
                            get: { selectedID ?? "" },
                            set: { newID in
                                appState.selectAmbiguousWindowInPreflight(
                                    zoneID: item.zone.id,
                                    windowID: newID.isEmpty ? nil : newID
                                )
                            }
                        )
                    ) {
                        Text("Leave unmoved").tag("")
                        ForEach(candidates) { win in
                            Text(win.disambiguationLabel).tag(win.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 190)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    private func optionsRow(for plan: LayoutApplyPreflightPlan) -> some View {
        HStack(spacing: 14) {
            Toggle(
                "Soft focus (bring matched apps forward without hiding/quitting others)",
                isOn: Binding(
                    get: { plan.softFocusEnabled },
                    set: { appState.setPreflightSoftFocus($0) }
                )
            )
            .toggleStyle(.checkbox)
            .font(.caption)

            Spacer()

            Text("Prior window positions will be captured for 1-click Undo.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func footer(for plan: LayoutApplyPreflightPlan) -> some View {
        HStack {
            Button("Cancel") {
                appState.cancelApplyPreflight()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            if !plan.missingApps.isEmpty {
                Button {
                    appState.launchMissingAppsInPreflight()
                } label: {
                    Label("Launch Missing Apps (\(plan.missingApps.count))", systemImage: "arrow.up.forward.app")
                }
                .help("Explicitly launch closed apps in this layout (and open any configured repo path or URL)")
            }

            Spacer()

            Button("Apply layout (\(plan.plannedMoveCount) move\(plan.plannedMoveCount == 1 ? "" : "s"))") {
                appState.confirmAndExecutePreflight()
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(plan.effectiveDisplay == nil)
        }
    }
}
