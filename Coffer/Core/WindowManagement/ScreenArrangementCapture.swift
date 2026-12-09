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
        let paired = makeCapturePartition(for: capped, usable: usable)
        let zones = paired.map(\.zone)

        let assignments: [AppAssignment] = paired.map { zone, win in
            AppAssignment(
                zoneID: zone.id,
                app: AssignedApp(bundleIdentifier: win.bundleIdentifier, displayName: win.appDisplayName)
            )
        }

        let draft = SavedLayout(
            id: UUID().uuidString.lowercased(),
            name: layoutName,
            targetDisplay: display.reference,
            rememberedDisplayFallback: nil,
            setupDisplays: nil,
            screenBlocking: ScreenBlockingSettings(),
            zones: zones,
            assignments: assignments,
            shortcut: nil,
            softFocus: nil,
            createdAt: now,
            updatedAt: now
        )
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
        let nonMinimized = windows.filter { !$0.isMinimized && $0.frame.width > 1 && $0.frame.height > 1 }
        let usable = display.usableFrame

        let primaryMatches = nonMinimized.filter { win in
            let intersection = usable.intersection(win.frame)
            guard !intersection.isNull else { return false }
            let winArea = win.frame.width * win.frame.height
            return intersection.width * intersection.height >= winArea * 0.35
        }
        var onDisplay = primaryMatches
        if onDisplay.isEmpty {
            onDisplay = nonMinimized.filter { win in
                let intersection = usable.intersection(win.frame)
                guard !intersection.isNull else { return false }
                let winArea = win.frame.width * win.frame.height
                return intersection.width * intersection.height >= winArea * 0.15
            }
        }
        guard !onDisplay.isEmpty else { return [] }

        let distinctZOrders = Set(onDisplay.compactMap(\.zOrderIndex))
        let hasZOrder = distinctZOrders.count >= 2

        // Filter out windows completely (or >85%) buried behind front tiled windows in z-order.
        let visibleOnDisplay: [DiscoveredWindow]
        if hasZOrder {
            let frontToBack = onDisplay.sorted { a, b in
                (a.zOrderIndex ?? Int.max) < (b.zOrderIndex ?? Int.max)
            }
            let gridSize = 32
            var occupied = Array(repeating: false, count: gridSize * gridSize)
            var kept: [DiscoveredWindow] = []

            for win in frontToBack {
                let inter = usable.intersection(win.frame)
                guard !inter.isNull, usable.width > 1, usable.height > 1 else { continue }
                let x0 = max(0, min(gridSize - 1, Int(floor(((inter.minX - usable.minX) / usable.width) * Double(gridSize)))))
                let x1 = max(x0 + 1, min(gridSize, Int(ceil(((inter.maxX - usable.minX) / usable.width) * Double(gridSize)))))
                let y0 = max(0, min(gridSize - 1, Int(floor(((inter.minY - usable.minY) / usable.height) * Double(gridSize)))))
                let y1 = max(y0 + 1, min(gridSize, Int(ceil(((inter.maxY - usable.minY) / usable.height) * Double(gridSize)))))

                var totalCells = 0
                var uncoveredCells = 0
                for gy in y0..<y1 {
                    for gx in x0..<x1 {
                        totalCells += 1
                        if !occupied[gy * gridSize + gx] {
                            uncoveredCells += 1
                        }
                    }
                }

                let uncoveredFractionOfWindow = Double(uncoveredCells) / Double(max(1, totalCells))
                let uncoveredFractionOfScreen = Double(uncoveredCells) / Double(gridSize * gridSize)
                guard uncoveredCells > 0 && (uncoveredFractionOfWindow >= 0.15 || uncoveredFractionOfScreen >= 0.04) else {
                    continue
                }
                for gy in y0..<y1 {
                    for gx in x0..<x1 {
                        occupied[gy * gridSize + gx] = true
                    }
                }
                kept.append(win)
            }
            visibleOnDisplay = kept.isEmpty ? [frontToBack[0]] : kept
        } else {
            visibleOnDisplay = onDisplay
        }

        // Keep one representative window per app (frontmost visible when z-order is known, else largest).
        var bestByApp: [String: DiscoveredWindow] = [:]
        for window in visibleOnDisplay {
            let key = window.bundleIdentifier.lowercased()
            if let existing = bestByApp[key] {
                if let zNew = window.zOrderIndex, let zOld = existing.zOrderIndex {
                    if zNew < zOld {
                        bestByApp[key] = window
                    }
                } else if window.frame.width * window.frame.height > existing.frame.width * existing.frame.height {
                    bestByApp[key] = window
                }
            } else {
                bestByApp[key] = window
            }
        }

        let deduped = Array(bestByApp.values)
        if hasZOrder {
            return deduped.sorted { a, b in
                let za = a.zOrderIndex ?? Int.max
                let zb = b.zOrderIndex ?? Int.max
                if za != zb { return za < zb }
                if abs(a.frame.midX - b.frame.midX) > 80 {
                    return a.frame.midX < b.frame.midX
                }
                return a.frame.midY < b.frame.midY
            }
        }
        return deduped.sorted { a, b in
            if abs(a.frame.midX - b.frame.midX) > 80 {
                return a.frame.midX < b.frame.midX
            }
            return a.frame.midY < b.frame.midY
        }
    }

    private struct NormalizedCaptureItem {
        var window: DiscoveredWindow
        var norm: NormalizedRect

        var midX: Double { norm.x + norm.width * 0.5 }
        var midY: Double { norm.y + norm.height * 0.5 }
    }

    private static func makeCapturePartition(
        for windows: [DiscoveredWindow],
        usable: CGRect
    ) -> [(zone: LayoutZone, window: DiscoveredWindow)] {
        guard !windows.isEmpty else { return [] }
        let items: [NormalizedCaptureItem] = windows.map { win in
            let clipped = usable.intersection(win.frame)
            let source = (clipped.isNull || clipped.width < 1 || clipped.height < 1) ? win.frame : clipped
            let nx = min(0.99, max(0.0, Double((source.minX - usable.minX) / max(1, usable.width))))
            let ny = min(0.99, max(0.0, Double((source.minY - usable.minY) / max(1, usable.height))))
            let nMaxX = min(1.0, max(nx + 0.01, Double((source.maxX - usable.minX) / max(1, usable.width))))
            let nMaxY = min(1.0, max(ny + 0.01, Double((source.maxY - usable.minY) / max(1, usable.height))))
            return NormalizedCaptureItem(
                window: win,
                norm: NormalizedRect(x: nx, y: ny, width: nMaxX - nx, height: nMaxY - ny)
            )
        }

        if let bsp = bspPartition(items: items, region: .fullScreen) {
            let ordered = bsp.sorted { a, b in
                if abs(a.rect.minY - b.rect.minY) > 0.05 {
                    return a.rect.minY < b.rect.minY
                }
                return a.rect.minX < b.rect.minX
            }
            let pairs: [(zone: LayoutZone, window: DiscoveredWindow)] = ordered.enumerated().map { idx, entry in
                let zone = LayoutZone(
                    id: "zone-\(idx + 1)",
                    label: entry.window.appDisplayName,
                    order: idx,
                    rect: entry.rect
                )
                return (zone, entry.window)
            }
            if (try? LayoutValidator.validateZones(pairs.map(\.zone))) != nil {
                return pairs
            }
        }

        // Spatial fallback: match each window to its closest unclaimed template zone center.
        let template = makeGaplessZones(forCount: items.count)
        var remainingItems = items
        var result: [(zone: LayoutZone, window: DiscoveredWindow)] = []
        for (idx, zone) in template.enumerated() {
            let zx = zone.rect.x + zone.rect.width * 0.5
            let zy = zone.rect.y + zone.rect.height * 0.5
            if let bestIdx = remainingItems.indices.min(by: { a, b in
                let da = hypot(remainingItems[a].midX - zx, remainingItems[a].midY - zy)
                let db = hypot(remainingItems[b].midX - zx, remainingItems[b].midY - zy)
                return da < db
            }) {
                let win = remainingItems.remove(at: bestIdx).window
                let labeledZone = LayoutZone(id: "zone-\(idx + 1)", label: win.appDisplayName, order: idx, rect: zone.rect)
                result.append((labeledZone, win))
            }
        }
        return result
    }

    private struct SplitCandidate {
        var crossPenalty: Double
        var balanceError: Double
        var firstItems: [NormalizedCaptureItem]
        var secondItems: [NormalizedCaptureItem]
        var firstRect: NormalizedRect
        var secondRect: NormalizedRect
    }

    private static func bspPartition(
        items: [NormalizedCaptureItem],
        region: NormalizedRect
    ) -> [(rect: NormalizedRect, window: DiscoveredWindow)]? {
        guard !items.isEmpty else { return nil }
        if items.count == 1 {
            return [(region, items[0].window)]
        }

        let minDim = ZonePartitionEngine.minimumZoneDimension
        var candidates: [SplitCandidate] = []

        func canFit(_ count: Int, in rect: NormalizedRect) -> Bool {
            guard rect.width >= minDim - 1e-6, rect.height >= minDim - 1e-6 else { return false }
            if count == 1 { return true }
            guard rect.area >= Double(count) * minDim * minDim - 1e-6 else { return false }
            return rect.width >= 2 * minDim - 1e-6 || rect.height >= 2 * minDim - 1e-6
        }

        // 1) Candidate vertical splits
        if region.width >= 2 * minDim - 1e-6 {
            let sortedX = items.sorted {
                if abs($0.midX - $1.midX) > 1e-4 { return $0.midX < $1.midX }
                return $0.midY < $1.midY
            }
            for k in 1..<sortedX.count {
                let firstGroup = Array(sortedX[..<k])
                let secondGroup = Array(sortedX[k...])
                let firstMax = firstGroup.map(\.norm.maxX).max() ?? region.minX
                let secondMin = secondGroup.map(\.norm.minX).min() ?? region.maxX
                let rawSplit = firstMax <= secondMin + 0.03
                    ? (firstMax + secondMin) * 0.5
                    : (firstGroup.last!.midX + secondGroup.first!.midX) * 0.5
                let snapped = (rawSplit * 100).rounded() / 100
                let splitPos = min(region.maxX - minDim, max(region.minX + minDim, snapped))

                let leftRect = NormalizedRect(x: region.x, y: region.y, width: splitPos - region.x, height: region.height)
                let rightRect = NormalizedRect(x: splitPos, y: region.y, width: region.maxX - splitPos, height: region.height)
                guard canFit(firstGroup.count, in: leftRect), canFit(secondGroup.count, in: rightRect) else {
                    continue
                }

                var cross = 0.0
                for item in firstGroup where item.norm.maxX > splitPos {
                    cross += (item.norm.maxX - splitPos) / max(0.01, item.norm.width)
                }
                for item in secondGroup where item.norm.minX < splitPos {
                    cross += (splitPos - item.norm.minX) / max(0.01, item.norm.width)
                }
                if firstMax > secondMin + 0.04 {
                    cross += 0.05
                }

                let firstArea = firstGroup.reduce(0.0) { $0 + $1.norm.area }
                let secondArea = secondGroup.reduce(0.0) { $0 + $1.norm.area }
                let targetRatio = firstArea / max(1e-6, firstArea + secondArea)
                let actualRatio = leftRect.width / max(1e-6, region.width)
                candidates.append(
                    SplitCandidate(
                        crossPenalty: cross,
                        balanceError: abs(actualRatio - targetRatio),
                        firstItems: firstGroup,
                        secondItems: secondGroup,
                        firstRect: leftRect,
                        secondRect: rightRect
                    )
                )
            }
        }

        // 2) Candidate horizontal splits
        if region.height >= 2 * minDim - 1e-6 {
            let sortedY = items.sorted {
                if abs($0.midY - $1.midY) > 1e-4 { return $0.midY < $1.midY }
                return $0.midX < $1.midX
            }
            for k in 1..<sortedY.count {
                let firstGroup = Array(sortedY[..<k])
                let secondGroup = Array(sortedY[k...])
                let firstMax = firstGroup.map(\.norm.maxY).max() ?? region.minY
                let secondMin = secondGroup.map(\.norm.minY).min() ?? region.maxY
                let rawSplit = firstMax <= secondMin + 0.03
                    ? (firstMax + secondMin) * 0.5
                    : (firstGroup.last!.midY + secondGroup.first!.midY) * 0.5
                let snapped = (rawSplit * 100).rounded() / 100
                let splitPos = min(region.maxY - minDim, max(region.minY + minDim, snapped))

                let topRect = NormalizedRect(x: region.x, y: region.y, width: region.width, height: splitPos - region.y)
                let bottomRect = NormalizedRect(x: region.x, y: splitPos, width: region.width, height: region.maxY - splitPos)
                guard canFit(firstGroup.count, in: topRect), canFit(secondGroup.count, in: bottomRect) else {
                    continue
                }

                var cross = 0.0
                for item in firstGroup where item.norm.maxY > splitPos {
                    cross += (item.norm.maxY - splitPos) / max(0.01, item.norm.height)
                }
                for item in secondGroup where item.norm.minY < splitPos {
                    cross += (splitPos - item.norm.minY) / max(0.01, item.norm.height)
                }
                if firstMax > secondMin + 0.04 {
                    cross += 0.05
                }

                let firstArea = firstGroup.reduce(0.0) { $0 + $1.norm.area }
                let secondArea = secondGroup.reduce(0.0) { $0 + $1.norm.area }
                let targetRatio = firstArea / max(1e-6, firstArea + secondArea)
                let actualRatio = topRect.height / max(1e-6, region.height)
                candidates.append(
                    SplitCandidate(
                        crossPenalty: cross,
                        balanceError: abs(actualRatio - targetRatio),
                        firstItems: firstGroup,
                        secondItems: secondGroup,
                        firstRect: topRect,
                        secondRect: bottomRect
                    )
                )
            }
        }

        let ranked = candidates.sorted { a, b in
            if abs(a.crossPenalty - b.crossPenalty) > 1e-4 {
                return a.crossPenalty < b.crossPenalty
            }
            return a.balanceError < b.balanceError
        }

        for candidate in ranked.prefix(6) {
            if let leftPart = bspPartition(items: candidate.firstItems, region: candidate.firstRect),
               let rightPart = bspPartition(items: candidate.secondItems, region: candidate.secondRect) {
                return leftPart + rightPart
            }
        }
        return nil
    }
}
