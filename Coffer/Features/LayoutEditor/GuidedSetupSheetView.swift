import SwiftUI

/// Guided first-run workflow (PRD §5.A / Phase 6):
/// Walks a first-time user through Accessibility access, choosing Regular vs Work setup,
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
                    Text("Welcome to \(ProductIdentity.displayName)")
                        .font(.title2.weight(.bold))
                    Text("Design workspaces on a visual canvas, keep them in ~/.config/coffer, and apply with a safety preview.")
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

            // Step 2: Setup profile + screen
            stepCard(
                number: "2",
                title: "Choose your setup & screen",
                subtitle: "Route this layout to the right monitor in your Regular (laptop/home) vs Work (desk) setup."
            ) {
                HStack(spacing: 10) {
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
                    .frame(width: 150)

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
                    .frame(width: 210)
                }
            }

            // Step 3: Starter template or Capture from screen
            stepCard(
                number: "3",
                title: "Create your first gapless layout",
                subtitle: appState.editor.trayApps.isEmpty
                    ? "No running apps detected yet — you can still save zones now and assign apps later."
                    : "Pick a gapless template or snapshot the windows already open on your screen."
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("Layout name", text: $layoutName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 170)

                        Picker("Preset", selection: $selectedPreset) {
                            ForEach(LayoutPreset.allCases) { preset in
                                Text(preset.title).tag(preset)
                            }
                        }
                        .frame(width: 150)

                        Button("Use template") {
                            appState.createGuidedStarterLayout(name: layoutName, preset: selectedPreset)
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            appState.captureCurrentScreenIntoDraft()
                            appState.completeGuidedOnboarding()
                            dismiss()
                        } label: {
                            Label("Capture screen instead", systemImage: "camera.viewfinder")
                        }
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
                    appState.completeGuidedOnboarding()
                    dismiss()
                }
            }
        }
        .padding(16)
        .frame(width: 500)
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
