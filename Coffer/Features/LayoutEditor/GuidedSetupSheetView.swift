import SwiftUI

/// Guided first-run workflow (PRD §5.A / Phase 6):
/// Walks a first-time user through Accessibility access, choosing a target display,
/// starting from a template or capturing the screen, and previewing their first apply.
/// Works cleanly even when the app tray is empty.
struct GuidedSetupSheetView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var layoutName = "My Workspace"
    @State private var selectedPreset: LayoutPreset = .mainAndStack

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Create your first workspace")
                        .font(.title2.weight(.bold))
                    Text("Pick a screen, start from a template or capture, then apply with a safety review.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "rectangle.3.group.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(Color.accentColor)
            }

            Divider()

            // Step 1: Permission
            stepCard(
                number: "1",
                title: "Accessibility permission",
                subtitle: appState.isAccessibilityTrusted
                    ? "Access is granted — Coffer can place and capture windows on demand."
                    : "Needed so Coffer can move, resize, and capture windows when you ask. Coffer never polls in the background."
            ) {
                if appState.isAccessibilityTrusted {
                    Label("Granted", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.caption.weight(.semibold))
                } else {
                    HStack(spacing: 8) {
                        Button("Grant Access…") {
                            appState.promptForAccessibilityPermission()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button("Open System Settings") {
                            appState.openAccessibilitySettings()
                        }
                        .controlSize(.small)
                    }
                }
            }

            // Step 2: Target screen
            stepCard(
                number: "2",
                title: "Choose your screen",
                subtitle: "Pick the display this workspace should arrange."
            ) {
                Picker(
                    "Target screen",
                    selection: Binding(
                        get: { appState.editor.currentSetupDisplay },
                        set: { appState.editor.updateTargetDisplayForActiveProfile($0) }
                    )
                ) {
                    ForEach(appState.editor.availableDisplays, id: \.self) { display in
                        Text(display.localizedName).tag(display)
                    }
                }
                .frame(width: 240)
            }

            // Step 3: Starter template or Capture from screen
            stepCard(
                number: "3",
                title: "Create your first gapless layout",
                subtitle: appState.editor.trayApps.isEmpty
                    ? "No running apps detected yet — you can still save zones now and assign apps later."
                    : "Pick a gapless template or snapshot the windows already open on your screen."
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
                        ForEach(LayoutPreset.allCases) { preset in
                            let isSelected = selectedPreset == preset
                            Button {
                                selectedPreset = preset
                            } label: {
                                VStack(spacing: 4) {
                                    LayoutWireframeThumbnail(zones: Self.previewZones(for: preset))
                                        .frame(height: 30)
                                    Text(preset.title)
                                        .font(.caption2.weight(isSelected ? .semibold : .regular))
                                        .foregroundStyle(isSelected ? .primary : .secondary)
                                        .lineLimit(1)
                                }
                                .padding(6)
                                .frame(maxWidth: .infinity)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: isSelected ? 1.5 : 0.75)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack(spacing: 8) {
                        TextField("Workspace name", text: $layoutName)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)

                        Button("Use template") {
                            appState.createGuidedStarterLayout(name: layoutName, preset: selectedPreset)
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button {
                            appState.captureCurrentScreenIntoDraft()
                            appState.completeFirstRunOnboarding()
                            dismiss()
                        } label: {
                            Label("Capture screen", systemImage: "camera.viewfinder")
                        }
                        .controlSize(.small)
                        .disabled(!appState.isAccessibilityTrusted)
                    }
                }
            }

            Divider()

            HStack {
                Text("Config folder: \(appState.configRootURL.path)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Skip for now") {
                    // Skip keeps the editor walkthrough available once so canvas tips still show.
                    appState.completeFirstRunOnboarding(markEditorWalkthroughComplete: false)
                    dismiss()
                }
            }
        }
        .padding(16)
        .frame(width: 520)
    }

    private static func previewZones(for preset: LayoutPreset) -> [LayoutZone] {
        var sample = SavedLayout.starterTwoColumn()
        ZonePartitionEngine.applyPreset(preset, to: &sample)
        return sample.zones
    }

    private func stepCard<Content: View>(
        number: String,
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(number)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Color.accentColor))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            content()
                .padding(.leading, 28)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }
}
