import SwiftUI

/// Keyboard-first quick placement & layout picker sheet (Phase 5).
/// Filter actions or saved layouts by typing and press Return to execute.
struct QuickPlacementPickerSheetView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""

    private var matchingPlacements: [QuickPlacement] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return QuickPlacement.allCases }
        return QuickPlacement.allCases.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed)
        }
    }

    private var matchingLayouts: [SavedLayout] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return appState.layouts }
        return appState.layouts.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Type a placement or layout name…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.headline)
                    .onSubmit {
                        runFirstMatch()
                    }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !matchingLayouts.isEmpty {
                        Text("Saved layouts — opens preflight")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(matchingLayouts) { layout in
                            Button {
                                dismiss()
                                appState.beginApplyPreflight(for: layout)
                            } label: {
                                HStack {
                                    Label(layout.name, systemImage: "rectangle.3.group.fill")
                                    Spacer()
                                    Text(layout.resolvedTargetDisplay(for: appState.activeSetupProfile).localizedName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if let sc = layout.shortcut {
                                        Text(sc.chord)
                                            .font(.caption2.monospaced())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(Color.primary.opacity(0.04))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if !matchingPlacements.isEmpty {
                        Text("Focused window placements")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(matchingPlacements) { placement in
                                Button {
                                    appState.performQuickPlacement(placement)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: placement.systemImage)
                                            .foregroundStyle(Color.accentColor)
                                        Text(placement.title)
                                            .font(.caption.weight(.medium))
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(Color.primary.opacity(0.05))
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 280)

            HStack {
                Text("Press Return to run the top match · Esc to close")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Close") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 480)
    }

    private func runFirstMatch() {
        if let firstLayout = matchingLayouts.first, !query.isEmpty {
            dismiss()
            appState.beginApplyPreflight(for: firstLayout)
        } else if let firstPlacement = matchingPlacements.first {
            appState.performQuickPlacement(firstPlacement)
            dismiss()
        }
    }
}
