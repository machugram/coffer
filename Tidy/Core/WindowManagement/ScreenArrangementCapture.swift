import CoreGraphics
import Foundation

/// Pure function converting live discovered windows on a target display into an editable gapless `SavedLayout` draft.
/// Satisfies the "record/snapshot what's on screen into a layout" workflow without pixel video recording.
enum ScreenArrangementCapture {
    /// Captures up to 4 unique apps on `display`, ordering windows spatially and snapping them into a valid gapless partition.
    static func captureDraft(
        from windows: [DiscoveredWindow],
        on display: ConnectedDisplay,
        profile: SetupProfile,
        layoutName: String = "Captured workspace",
        now: Date = Date()
    ) -> SavedLayout? {
        let onDisplay = windows.filter { win in
            let intersection = display.usableFrame.intersection(win.frame)
            return intersection.width * intersection.height >= (win.frame.width * win.frame.height * 0.35)
        }

        // Deduplicate by bundleIdentifier (one app per zone in MVP), keeping the largest window per app.
        var bestByApp: [String: DiscoveredWindow] = [:]
        for window in onDisplay {
            let key = window.bundleIdentifier.lowercased()
            if let existing = bestByApp[key] {
                if window.frame.width * window.frame.height > existing.frame.width * existing.frame.height {
                    bestByApp[key] = window
                }
            } else {
                bestByApp[key] = window
            }
        }

        let uniqueWindows = Array(bestByApp.values)
        guard !uniqueWindows.isEmpty else { return nil }

        // Sort left-to-right, then top-to-bottom by window center.
        let sorted = uniqueWindows.sorted { a, b in
            if abs(a.frame.midX - b.frame.midX) > 80 {
                return a.frame.midX < b.frame.midX
            }
            return a.frame.midY < b.frame.midY
        }

        let capped = Array(sorted.prefix(4))
        let usable = display.usableFrame

        let zones: [LayoutZone]
        switch capped.count {
        case 1:
            zones = [
                LayoutZone(id: "zone-1", label: capped[0].appDisplayName, order: 0, rect: .fullScreen),
            ]
        case 2:
            let w0 = clampedRatio(
                Double((capped[0].frame.midX - usable.minX) / max(1, usable.width)),
                fallback: 0.5
            )
            // Use the relative width of the left window to set the split line cleanly.
            let splitX = clampedSplit(
                Double(capped[0].frame.width / max(1, capped[0].frame.width + capped[1].frame.width)),
                fallback: w0
            )
            zones = [
                LayoutZone(id: "zone-1", label: "Left", order: 0, rect: NormalizedRect(x: 0, y: 0, width: splitX, height: 1)),
                LayoutZone(id: "zone-2", label: "Right", order: 1, rect: NormalizedRect(x: splitX, y: 0, width: 1 - splitX, height: 1)),
            ]
        case 3:
            // Determine whether the 3 windows look more like 3 columns or Main + right stack.
            let rightPairVerticalOverlap = min(capped[1].frame.maxX, capped[2].frame.maxX) - max(capped[1].frame.minX, capped[2].frame.minX)
            let rightPairWidth = min(capped[1].frame.width, capped[2].frame.width)
            if rightPairVerticalOverlap > rightPairWidth * 0.45 {
                let mainWidth = clampedSplit(Double(capped[0].frame.width / max(1, usable.width)), fallback: 0.6)
                let rightOrdered = [capped[1], capped[2]].sorted { $0.frame.midY < $1.frame.midY }
                let topHeight = clampedSplit(
                    Double(rightOrdered[0].frame.height / max(1, rightOrdered[0].frame.height + rightOrdered[1].frame.height)),
                    fallback: 0.5
                )
                zones = [
                    LayoutZone(id: "zone-1", label: "Main", order: 0, rect: NormalizedRect(x: 0, y: 0, width: mainWidth, height: 1)),
                    LayoutZone(id: "zone-2", label: "Top right", order: 1, rect: NormalizedRect(x: mainWidth, y: 0, width: 1 - mainWidth, height: topHeight)),
                    LayoutZone(id: "zone-3", label: "Bottom right", order: 2, rect: NormalizedRect(x: mainWidth, y: topHeight, width: 1 - mainWidth, height: 1 - topHeight)),
                ]
            } else {
                zones = LayoutPreset.threeColumns.makeZones()
            }
        default:
            zones = LayoutPreset.grid2x2.makeZones()
        }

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

    private static func clampedSplit(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(0.80, max(0.20, (value * 20).rounded() / 20))
    }

    private static func clampedRatio(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(0.80, max(0.20, value))
    }
}
