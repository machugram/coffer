import CoreGraphics
import Foundation

/// Pure function converting live discovered windows on a target display into an editable gapless `SavedLayout` draft.
/// Satisfies the "record/snapshot what's on screen into a layout" workflow without pixel video recording.
enum ScreenArrangementCapture {
    /// Capture / Add Visible ceiling: 8 unique apps per display (workspace size, not a desktop dump).
    /// The canvas editor itself is not capped — this only limits automatic capture.
    static let captureCeiling = 8

    /// Captures up to `captureCeiling` unique apps on `display`, ordering windows spatially
    /// and snapping them into a valid gapless partition.
    static func captureDraft(
        from windows: [DiscoveredWindow],
        on display: ConnectedDisplay,
        profile: SetupProfile,
        layoutName: String = "Captured workspace",
        now: Date = Date()
    ) -> SavedLayout? {
        let uniqueWindows = uniqueOnDisplayWindows(from: windows, on: display)
        guard !uniqueWindows.isEmpty else { return nil }

        let capped = Array(uniqueWindows.prefix(captureCeiling))
        let usable = display.usableFrame
        let zones = makeCaptureZones(for: capped, usable: usable)

        let assignments: [AppAssignment] = zip(zones, capped).map { zone, win in
            AppAssignment(
                zoneID: zone.id,
                app: AssignedApp(bundleIdentifier: win.bundleIdentifier, displayName: win.appDisplayName)
            )
        }

        var draft = SavedLayout(
            id: UUID().uuidString.lowercased(),
            name: layoutName,
            targetDisplay: display.reference,
            rememberedDisplayFallback: nil,
            setupDisplays: SetupDisplayTargets(
                regularDisplay: display.reference,
                workDisplay: display.reference
            ),
            screenBlocking: ScreenBlockingSettings(),
            zones: zones,
            assignments: assignments,
            shortcut: nil,
            softFocus: nil,
            createdAt: now,
            updatedAt: now
        )
        draft.setTargetDisplay(display.reference, for: profile)
        return draft
    }

    /// Assigns currently visible, unassigned apps into empty (unassigned, non-blocked) zones
    /// of `layout` without replacing the partition. Returns how many zones were filled.
    @discardableResult
    static func fillUnassignedZones(
        in layout: inout SavedLayout,
        from windows: [DiscoveredWindow],
        on display: ConnectedDisplay
    ) -> Int {
        let assignedBundles = Set(layout.assignments.map { $0.app.bundleIdentifier.lowercased() })
        let candidates = uniqueOnDisplayWindows(from: windows, on: display)
            .filter { !assignedBundles.contains($0.bundleIdentifier.lowercased()) }

        let emptyZones = layout.zones
            .filter { !$0.isScreenBlocked && ZonePartitionEngine.assignedApp(forZone: $0.id, in: layout) == nil }
            .sorted { $0.order < $1.order }

        var filled = 0
        for (zone, window) in zip(emptyZones, candidates) {
            ZonePartitionEngine.assignApp(
                AssignedApp(bundleIdentifier: window.bundleIdentifier, displayName: window.appDisplayName),
                toZone: zone.id,
                in: &layout
            )
            filled += 1
        }
        if filled > 0 {
            layout.updatedAt = Date()
        }
        return filled
    }

    /// Gapless zone templates for 1–8 apps (used by capture and MCP staging).
    static func makeGaplessZones(forCount count: Int, labels: [String] = []) -> [LayoutZone] {
        let n = min(captureCeiling, max(1, count))
        let rects: [NormalizedRect]
        switch n {
        case 1:
            rects = [.fullScreen]
        case 2:
            rects = [
                NormalizedRect(x: 0, y: 0, width: 0.5, height: 1),
                NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 1),
            ]
        case 3:
            rects = LayoutPreset.mainAndStack.makeZones().map(\.rect)
        case 4:
            rects = LayoutPreset.grid2x2.makeZones().map(\.rect)
        case 5:
            // Full-height main column + 2×2 stack on the remaining width.
            rects = [
                NormalizedRect(x: 0, y: 0, width: 0.34, height: 1),
                NormalizedRect(x: 0.34, y: 0, width: 0.33, height: 0.5),
                NormalizedRect(x: 0.67, y: 0, width: 0.33, height: 0.5),
                NormalizedRect(x: 0.34, y: 0.5, width: 0.33, height: 0.5),
                NormalizedRect(x: 0.67, y: 0.5, width: 0.33, height: 0.5),
            ]
        case 6:
            // 3×2 grid (0.33 / 0.34 / 0.33) so the union is exactly 1.0.
            rects = [
                NormalizedRect(x: 0, y: 0, width: 0.33, height: 0.5),
                NormalizedRect(x: 0.33, y: 0, width: 0.34, height: 0.5),
                NormalizedRect(x: 0.67, y: 0, width: 0.33, height: 0.5),
                NormalizedRect(x: 0, y: 0.5, width: 0.33, height: 0.5),
                NormalizedRect(x: 0.33, y: 0.5, width: 0.34, height: 0.5),
                NormalizedRect(x: 0.67, y: 0.5, width: 0.33, height: 0.5),
            ]
        case 7:
            // 3 across the top, 4 across the bottom.
            rects = [
                NormalizedRect(x: 0, y: 0, width: 0.33, height: 0.5),
                NormalizedRect(x: 0.33, y: 0, width: 0.34, height: 0.5),
                NormalizedRect(x: 0.67, y: 0, width: 0.33, height: 0.5),
                NormalizedRect(x: 0, y: 0.5, width: 0.25, height: 0.5),
                NormalizedRect(x: 0.25, y: 0.5, width: 0.25, height: 0.5),
                NormalizedRect(x: 0.50, y: 0.5, width: 0.25, height: 0.5),
                NormalizedRect(x: 0.75, y: 0.5, width: 0.25, height: 0.5),
            ]
        default:
            // 4×2 grid.
            rects = [
                NormalizedRect(x: 0, y: 0, width: 0.25, height: 0.5),
                NormalizedRect(x: 0.25, y: 0, width: 0.25, height: 0.5),
                NormalizedRect(x: 0.50, y: 0, width: 0.25, height: 0.5),
                NormalizedRect(x: 0.75, y: 0, width: 0.25, height: 0.5),
                NormalizedRect(x: 0, y: 0.5, width: 0.25, height: 0.5),
                NormalizedRect(x: 0.25, y: 0.5, width: 0.25, height: 0.5),
                NormalizedRect(x: 0.50, y: 0.5, width: 0.25, height: 0.5),
                NormalizedRect(x: 0.75, y: 0.5, width: 0.25, height: 0.5),
            ]
        }

        return rects.enumerated().map { idx, rect in
            let label = idx < labels.count && !labels[idx].isEmpty ? labels[idx] : "Zone \(idx + 1)"
            return LayoutZone(id: "zone-\(idx + 1)", label: label, order: idx, rect: rect)
        }
    }

    // MARK: - Private helpers

    private static func uniqueOnDisplayWindows(
        from windows: [DiscoveredWindow],
        on display: ConnectedDisplay
    ) -> [DiscoveredWindow] {
        let onDisplay = windows.filter { win in
            let intersection = display.usableFrame.intersection(win.frame)
            return intersection.width * intersection.height >= (win.frame.width * win.frame.height * 0.35)
        }

        var bestByApp: [String: DiscoveredWindow] = [:]
        for window in onDisplay {
            let key = window.bundleIdentifier.lowercased()
            if let existing = bestByApp[key] {
                if window.frame.width * window.frame.height > existing.frame.width * window.frame.height {
                    bestByApp[key] = window
                }
            } else {
                bestByApp[key] = window
            }
        }

        return Array(bestByApp.values).sorted { a, b in
            if abs(a.frame.midX - b.frame.midX) > 80 {
                return a.frame.midX < b.frame.midX
            }
            return a.frame.midY < b.frame.midY
        }
    }

    private static func makeCaptureZones(for windows: [DiscoveredWindow], usable: CGRect) -> [LayoutZone] {
        let labels = windows.map(\.appDisplayName)
        switch windows.count {
        case 1:
            return [
                LayoutZone(id: "zone-1", label: labels[0], order: 0, rect: .fullScreen),
            ]
        case 2:
            let w0 = clampedRatio(
                Double((windows[0].frame.midX - usable.minX) / max(1, usable.width)),
                fallback: 0.5
            )
            let splitX = clampedSplit(
                Double(windows[0].frame.width / max(1, windows[0].frame.width + windows[1].frame.width)),
                fallback: w0
            )
            return [
                LayoutZone(id: "zone-1", label: "Left", order: 0, rect: NormalizedRect(x: 0, y: 0, width: splitX, height: 1)),
                LayoutZone(id: "zone-2", label: "Right", order: 1, rect: NormalizedRect(x: splitX, y: 0, width: 1 - splitX, height: 1)),
            ]
        case 3:
            let rightPairVerticalOverlap = min(windows[1].frame.maxX, windows[2].frame.maxX) - max(windows[1].frame.minX, windows[2].frame.minX)
            let rightPairWidth = min(windows[1].frame.width, windows[2].frame.width)
            if rightPairVerticalOverlap > rightPairWidth * 0.45 {
                let mainWidth = clampedSplit(Double(windows[0].frame.width / max(1, usable.width)), fallback: 0.6)
                let rightOrdered = [windows[1], windows[2]].sorted { $0.frame.midY < $1.frame.midY }
                let topHeight = clampedSplit(
                    Double(rightOrdered[0].frame.height / max(1, rightOrdered[0].frame.height + rightOrdered[1].frame.height)),
                    fallback: 0.5
                )
                return [
                    LayoutZone(id: "zone-1", label: "Main", order: 0, rect: NormalizedRect(x: 0, y: 0, width: mainWidth, height: 1)),
                    LayoutZone(id: "zone-2", label: "Top right", order: 1, rect: NormalizedRect(x: mainWidth, y: 0, width: 1 - mainWidth, height: topHeight)),
                    LayoutZone(id: "zone-3", label: "Bottom right", order: 2, rect: NormalizedRect(x: mainWidth, y: topHeight, width: 1 - mainWidth, height: 1 - topHeight)),
                ]
            }
            return LayoutPreset.threeColumns.makeZones()
        default:
            return makeGaplessZones(forCount: windows.count, labels: labels)
        }
    }

    private static func clampedSplit(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(0.80, max(0.20, (value * 20).rounded() / 20))
    }

    private static func clampedRatio(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(0.80, max(0.20, value))
    }
}
