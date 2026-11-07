import Foundation

enum SplitAxis: String, CaseIterable, Identifiable, Sendable {
    /// Splits a zone into left and right columns.
    case vertical
    /// Splits a zone into top and bottom rows.
    case horizontal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .vertical: return "Split left / right"
        case .horizontal: return "Split top / bottom"
        }
    }
}

enum ZoneEdge: String, CaseIterable, Identifiable, Sendable {
    case left
    case right
    case top
    case bottom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .left: return "Left edge"
        case .right: return "Right edge"
        case .top: return "Top edge"
        case .bottom: return "Bottom edge"
        }
    }
}

enum LayoutPreset: String, CaseIterable, Identifiable, Sendable {
    case twoColumns
    case mainAndStack
    case threeColumns
    case grid2x2

    var id: String { rawValue }

    var title: String {
        switch self {
        case .twoColumns: return "2 columns"
        case .mainAndStack: return "Main + stack"
        case .threeColumns: return "3 columns"
        case .grid2x2: return "2×2 grid"
        }
    }

    func makeZones() -> [LayoutZone] {
        switch self {
        case .twoColumns:
            return [
                LayoutZone(id: "zone-1", label: "Left", order: 0, rect: NormalizedRect(x: 0, y: 0, width: 0.5, height: 1)),
                LayoutZone(id: "zone-2", label: "Right", order: 1, rect: NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 1)),
            ]
        case .mainAndStack:
            return [
                LayoutZone(id: "zone-1", label: "Main", order: 0, rect: NormalizedRect(x: 0, y: 0, width: 0.6, height: 1)),
                LayoutZone(id: "zone-2", label: "Top right", order: 1, rect: NormalizedRect(x: 0.6, y: 0, width: 0.4, height: 0.5)),
                LayoutZone(id: "zone-3", label: "Bottom right", order: 2, rect: NormalizedRect(x: 0.6, y: 0.5, width: 0.4, height: 0.5)),
            ]
        case .threeColumns:
            let w1 = 0.33
            let w2 = 0.34
            let w3 = 0.33
            return [
                LayoutZone(id: "zone-1", label: "Left", order: 0, rect: NormalizedRect(x: 0, y: 0, width: w1, height: 1)),
                LayoutZone(id: "zone-2", label: "Center", order: 1, rect: NormalizedRect(x: w1, y: 0, width: w2, height: 1)),
                LayoutZone(id: "zone-3", label: "Right", order: 2, rect: NormalizedRect(x: w1 + w2, y: 0, width: w3, height: 1)),
            ]
        case .grid2x2:
            return [
                LayoutZone(id: "zone-1", label: "Top left", order: 0, rect: NormalizedRect(x: 0, y: 0, width: 0.5, height: 0.5)),
                LayoutZone(id: "zone-2", label: "Top right", order: 1, rect: NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 0.5)),
                LayoutZone(id: "zone-3", label: "Bottom left", order: 2, rect: NormalizedRect(x: 0, y: 0.5, width: 0.5, height: 0.5)),
                LayoutZone(id: "zone-4", label: "Bottom right", order: 3, rect: NormalizedRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)),
            ]
        }
    }
}

/// Pure, gapless-preserving geometry and assignment operations for the canvas editor.
enum ZonePartitionEngine {
    static let minimumZoneDimension = 0.12
    private static let epsilon = LayoutValidator.epsilon

    // MARK: - Split / Add

    /// Splits `zoneID` along `axis` at `ratio` (`0.15...0.85`), returning updated layout and the newly created zone's ID.
    @discardableResult
    static func splitZone(
        in layout: inout SavedLayout,
        zoneID: String,
        axis: SplitAxis,
        ratio: Double = 0.5
    ) -> String? {
        guard let index = layout.zones.firstIndex(where: { $0.id == zoneID }) else {
            return nil
        }

        let clampedRatio = min(0.85, max(0.15, ratio))
        let original = layout.zones[index]
        let r = original.rect

        let firstRect: NormalizedRect
        let secondRect: NormalizedRect

        switch axis {
        case .vertical:
            let w1 = r.width * clampedRatio
            let w2 = r.width - w1
            guard w1 >= minimumZoneDimension, w2 >= minimumZoneDimension else { return nil }
            firstRect = NormalizedRect(x: r.x, y: r.y, width: w1, height: r.height)
            secondRect = NormalizedRect(x: r.x + w1, y: r.y, width: w2, height: r.height)
        case .horizontal:
            let h1 = r.height * clampedRatio
            let h2 = r.height - h1
            guard h1 >= minimumZoneDimension, h2 >= minimumZoneDimension else { return nil }
            firstRect = NormalizedRect(x: r.x, y: r.y, width: r.width, height: h1)
            secondRect = NormalizedRect(x: r.x, y: r.y + h1, width: r.width, height: h2)
        }

        let newID = nextZoneID(existing: layout.zones)
        layout.zones[index].rect = firstRect

        let newZone = LayoutZone(
            id: newID,
            label: "Zone \(layout.zones.count + 1)",
            order: layout.zones.count,
            rect: secondRect
        )
        layout.zones.insert(newZone, at: index + 1)
        normalizeZoneOrders(&layout.zones)
        return newID
    }

    /// Adds a zone by splitting the selected zone (or the largest zone if none is selected) along its longer axis.
    @discardableResult
    static func addZone(in layout: inout SavedLayout, preferredZoneID: String?) -> String? {
        let target: LayoutZone? = {
            if let preferredZoneID,
               let match = layout.zones.first(where: { $0.id == preferredZoneID }) {
                return match
            }
            return layout.zones.max(by: { $0.rect.area < $1.rect.area })
        }()

        guard let zone = target else { return nil }
        let preferredAxis: SplitAxis = zone.rect.width >= zone.rect.height ? .vertical : .horizontal
        if let created = splitZone(in: &layout, zoneID: zone.id, axis: preferredAxis) {
            return created
        }
        let fallbackAxis: SplitAxis = preferredAxis == .vertical ? .horizontal : .vertical
        return splitZone(in: &layout, zoneID: zone.id, axis: fallbackAxis)
    }

    // MARK: - Remove / Merge

    /// Removes `zoneID` while preserving a gapless partition by expanding adjacent neighbor zones into its space.
    /// Returns `true` if removed. Refuses to remove the last remaining zone.
    @discardableResult
    static func removeZone(in layout: inout SavedLayout, zoneID: String) -> Bool {
        guard layout.zones.count > 1,
              let removeIndex = layout.zones.firstIndex(where: { $0.id == zoneID }) else {
            return false
        }

        let removed = layout.zones[removeIndex].rect
        var remaining = layout.zones
        remaining.remove(at: removeIndex)

        if let merged = tryExpandNeighbors(toFill: removed, in: remaining) {
            layout.zones = merged
            normalizeZoneOrders(&layout.zones)
            layout.assignments.removeAll { $0.zoneID == zoneID }
            return true
        }

        return false
    }

    private static func tryExpandNeighbors(toFill target: NormalizedRect, in zones: [LayoutZone]) -> [LayoutZone]? {
        // Try each of the 4 sides of `target`:
        // 1) Neighbors on the left (`maxX == target.minX`) spanning `target.minY ... target.maxY`
        // 2) Neighbors on the right (`minX == target.maxX`) spanning `target.minY ... target.maxY`
        // 3) Neighbors on the top (`maxY == target.minY`) spanning `target.minX ... target.maxX`
        // 4) Neighbors on the bottom (`minY == target.maxY`) spanning `target.minX ... target.maxX`
        for side in [ZoneEdge.left, .right, .top, .bottom] {
            var candidate = zones
            var matchedIndices: [Int] = []
            var coveredSpan = 0.0

            for idx in candidate.indices {
                let r = candidate[idx].rect
                switch side {
                case .left:
                    if abs(r.maxX - target.minX) <= 1e-4,
                       r.minY >= target.minY - 1e-4,
                       r.maxY <= target.maxY + 1e-4 {
                        matchedIndices.append(idx)
                        coveredSpan += r.height
                    }
                case .right:
                    if abs(r.minX - target.maxX) <= 1e-4,
                       r.minY >= target.minY - 1e-4,
                       r.maxY <= target.maxY + 1e-4 {
                        matchedIndices.append(idx)
                        coveredSpan += r.height
                    }
                case .top:
                    if abs(r.maxY - target.minY) <= 1e-4,
                       r.minX >= target.minX - 1e-4,
                       r.maxX <= target.maxX + 1e-4 {
                        matchedIndices.append(idx)
                        coveredSpan += r.width
                    }
                case .bottom:
                    if abs(r.minY - target.maxY) <= 1e-4,
                       r.minX >= target.minX - 1e-4,
                       r.maxX <= target.maxX + 1e-4 {
                        matchedIndices.append(idx)
                        coveredSpan += r.width
                    }
                }
            }

            let requiredSpan = (side == .left || side == .right) ? target.height : target.width
            guard !matchedIndices.isEmpty, abs(coveredSpan - requiredSpan) <= 1e-3 else {
                continue
            }

            for idx in matchedIndices {
                var r = candidate[idx].rect
                switch side {
                case .left:
                    r.width = target.maxX - r.minX
                case .right:
                    let oldMaxX = r.maxX
                    r.x = target.minX
                    r.width = oldMaxX - target.minX
                case .top:
                    r.height = target.maxY - r.minY
                case .bottom:
                    let oldMaxY = r.maxY
                    r.y = target.minY
                    r.height = oldMaxY - target.minY
                }
                candidate[idx].rect = r
            }

            if (try? LayoutValidator.validateZones(candidate)) != nil {
                return candidate
            }
        }
        return nil
    }

    // MARK: - Resize shared edge

    /// Returns which edges of `zoneID` are interior boundaries that can be nudged.
    static func adjustableEdges(for zoneID: String, in layout: SavedLayout) -> [ZoneEdge] {
        guard let zone = layout.zones.first(where: { $0.id == zoneID }) else { return [] }
        var edges: [ZoneEdge] = []
        if zone.rect.minX > 1e-3 { edges.append(.left) }
        if zone.rect.maxX < 1.0 - 1e-3 { edges.append(.right) }
        if zone.rect.minY > 1e-3 { edges.append(.top) }
        if zone.rect.maxY < 1.0 - 1e-3 { edges.append(.bottom) }
        return edges
    }

    /// Shifts the shared interior line on `edge` of `zoneID` by `delta` (positive moves right/down, negative moves left/up).
    /// Only commits the change if all affected zones stay ≥ `minimumZoneDimension` and the layout remains gapless.
    @discardableResult
    static func nudgeEdge(
        in layout: inout SavedLayout,
        zoneID: String,
        edge: ZoneEdge,
        delta: Double
    ) -> Bool {
        guard abs(delta) > epsilon,
              let zone = layout.zones.first(where: { $0.id == zoneID }) else {
            return false
        }

        let boundary: Double
        let isVerticalLine: Bool
        switch edge {
        case .left:
            boundary = zone.rect.minX
            isVerticalLine = true
        case .right:
            boundary = zone.rect.maxX
            isVerticalLine = true
        case .top:
            boundary = zone.rect.minY
            isVerticalLine = false
        case .bottom:
            boundary = zone.rect.maxY
            isVerticalLine = false
        }

        guard boundary > 1e-3, boundary < 1.0 - 1e-3 else { return false }
        let targetBoundary = min(1.0 - minimumZoneDimension, max(minimumZoneDimension, boundary + delta))
        let actualDelta = targetBoundary - boundary
        guard abs(actualDelta) > epsilon else { return false }

        var candidate = layout.zones
        for idx in candidate.indices {
            var r = candidate[idx].rect
            if isVerticalLine {
                if abs(r.maxX - boundary) <= 1e-4 {
                    let newWidth = r.width + actualDelta
                    guard newWidth >= minimumZoneDimension else { return false }
                    r.width = newWidth
                } else if abs(r.minX - boundary) <= 1e-4 {
                    let newWidth = r.width - actualDelta
                    guard newWidth >= minimumZoneDimension else { return false }
                    r.x += actualDelta
                    r.width = newWidth
                }
            } else {
                if abs(r.maxY - boundary) <= 1e-4 {
                    let newHeight = r.height + actualDelta
                    guard newHeight >= minimumZoneDimension else { return false }
                    r.height = newHeight
                } else if abs(r.minY - boundary) <= 1e-4 {
                    let newHeight = r.height - actualDelta
                    guard newHeight >= minimumZoneDimension else { return false }
                    r.y += actualDelta
                    r.height = newHeight
                }
            }
            candidate[idx].rect = r
        }

        guard (try? LayoutValidator.validateZones(candidate)) != nil else {
            return false
        }
        layout.zones = candidate
        return true
    }

    // MARK: - Reset / Presets

    static func applyPreset(_ preset: LayoutPreset, to layout: inout SavedLayout) {
        let newZones = preset.makeZones()
        // Preserve assignments in matching order where possible.
        let previousApps = layout.assignments.map(\.app)
        layout.zones = newZones
        var preserved: [AppAssignment] = []
        for (idx, app) in previousApps.enumerated() where idx < newZones.count {
            preserved.append(AppAssignment(zoneID: newZones[idx].id, app: app))
        }
        layout.assignments = preserved
    }

    // MARK: - App assignments (one app per zone, one zone per app)

    static func assignApp(_ app: AssignedApp, toZone zoneID: String, in layout: inout SavedLayout) {
        guard layout.zones.contains(where: { $0.id == zoneID }) else { return }
        let normalizedBundleID = app.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedBundleID.isEmpty else { return }

        // Clear any previous zone holding this app and any previous app in `zoneID`.
        layout.assignments.removeAll {
            $0.zoneID == zoneID ||
            $0.app.bundleIdentifier.lowercased() == normalizedBundleID
        }
        layout.assignments.append(AppAssignment(zoneID: zoneID, app: app))
    }

    static func clearAssignment(inZone zoneID: String, in layout: inout SavedLayout) {
        layout.assignments.removeAll { $0.zoneID == zoneID }
    }

    static func unassignApp(bundleIdentifier: String, in layout: inout SavedLayout) {
        let key = bundleIdentifier.lowercased()
        layout.assignments.removeAll { $0.app.bundleIdentifier.lowercased() == key }
    }

    static func assignedApp(forZone zoneID: String, in layout: SavedLayout) -> AssignedApp? {
        layout.assignments.first(where: { $0.zoneID == zoneID })?.app
    }

    static func assignedZone(forApp bundleIdentifier: String, in layout: SavedLayout) -> LayoutZone? {
        let key = bundleIdentifier.lowercased()
        guard let zoneID = layout.assignments.first(where: { $0.app.bundleIdentifier.lowercased() == key })?.zoneID else {
            return nil
        }
        return layout.zones.first(where: { $0.id == zoneID })
    }

    // MARK: - Private helpers

    private static func nextZoneID(existing: [LayoutZone]) -> String {
        let ids = Set(existing.map(\.id))
        var n = existing.count + 1
        while ids.contains("zone-\(n)") {
            n += 1
        }
        return "zone-\(n)"
    }

    private static func normalizeZoneOrders(_ zones: inout [LayoutZone]) {
        for idx in zones.indices {
            zones[idx].order = idx
        }
    }
}
