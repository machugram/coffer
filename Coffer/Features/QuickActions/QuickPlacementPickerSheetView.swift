import SwiftUI

/// Keyboard-first quick placement & layout picker sheet (Phase 5).
/// Filter actions or saved layouts by typing and press Return to execute.
struct QuickPlacementPickerSheetView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var selectedIndex = 0
    @FocusState private var isSearchFocused: Bool

    private enum MatchItem: Hashable {
        case layout(SavedLayout)
        case placement(QuickPlacement)
    }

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

    private var orderedMatches: [MatchItem] {
        matchingLayouts.map(MatchItem.layout) + matchingPlacements.map(MatchItem.placement)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Type a placement or workspace name…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.headline)
                    .focused($isSearchFocused)
                    .onSubmit {
                        runSelectedMatch()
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
                        Text("Saved workspaces — apply or review")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(Array(matchingLayouts.enumerated()), id: \.element.id) { idx, layout in
                            let isSelected = idx == clampedSelectedIndex
                            Button {
                                run(.layout(layout))
                            } label: {
                                HStack(spacing: 8) {
                                    LayoutWireframeThumbnail(
                                        zones: layout.zones,
                                        assignedZoneIDs: Set(layout.assignments.map(\.zoneID))
                                    )
                                    .frame(width: 24, height: 16)

                                    Text(layout.name)
                                        .font(.callout.weight(.medium))
                                    Spacer()
                                    let targetDisplayName = DisplayGeometry.resolveDisplay(
                                        for: layout,
                                        profile: appState.activeSetupProfile,
                                        connected: appState.connectedDisplaysList
                                    )?.reference.localizedName ?? layout.resolvedTargetDisplay(for: appState.activeSetupProfile).localizedName
                                    Text(targetDisplayName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if let sc = layout.shortcut, !sc.chord.isEmpty {
                                        Text(ShortcutValidator.displaySymbolString(for: sc.chord))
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
                                        .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.04))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(isSelected ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering in
                                if hovering { selectedIndex = idx }
                            }
                        }
                    }

                    if !matchingPlacements.isEmpty {
                        Text("Focused window placements")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        let layoutOffset = matchingLayouts.count
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(Array(matchingPlacements.enumerated()), id: \.element.id) { idx, placement in
                                let flatIndex = layoutOffset + idx
                                let isSelected = flatIndex == clampedSelectedIndex
                                Button {
                                    run(.placement(placement))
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
                                            .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(isSelected ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                                .onHover { hovering in
                                    if hovering { selectedIndex = flatIndex }
                                }
                            }
                        }
                    }

                    if orderedMatches.isEmpty {
                        Text("No matching workspaces or placements.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 20)
                    }
                }
            }
            .frame(maxHeight: 280)

            HStack {
                Text("↑↓ select · ↩ run · Esc close")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Close") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(14)
        .frame(width: 440)
        .onAppear {
            selectedIndex = 0
            isSearchFocused = true
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
        .onKeyPress(.downArrow) {
            moveSelection(by: 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            moveSelection(by: -1)
            return .handled
        }
    }

    private var clampedSelectedIndex: Int {
        guard !orderedMatches.isEmpty else { return 0 }
        return min(max(0, selectedIndex), orderedMatches.count - 1)
    }

    private func moveSelection(by delta: Int) {
        let count = orderedMatches.count
        guard count > 0 else { return }
        selectedIndex = (clampedSelectedIndex + delta + count) % count
    }

    private func runSelectedMatch() {
        let matches = orderedMatches
        guard !matches.isEmpty else { return }
        run(matches[clampedSelectedIndex])
    }

    private func run(_ item: MatchItem) {
        switch item {
        case .layout(let layout):
            dismiss()
            DispatchQueue.main.async {
                _ = appState.applyOrReviewLayout(layout, presentEditorForReview: false)
            }
        case .placement(let placement):
            appState.performQuickPlacement(placement)
            dismiss()
        }
    }
}
