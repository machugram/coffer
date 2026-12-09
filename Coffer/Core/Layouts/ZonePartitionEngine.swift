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

/// Represents an interactive shared interior divider line on the canvas that the user can drag directly.
struct CanvasDivider: Equatable, Identifiable, Sendable {
    var id: String
    /// `true` for a vertical divider line (moves left/right along X), `false` for a horizontal divider line (moves up/down along Y).
    var isVertical: Bool
    /// Normalized position (`0...1`) along the perpendicular axis (`x` for vertical, `y` for horizontal).
    var position: Double
    /// Span start (`0...1`) along the parallel axis (`minY` for vertical, `minX` for horizontal).
    var spanStart: Double
    /// Span end (`0...1`) along the parallel axis (`maxY` for vertical, `maxX` for horizontal).
    var spanEnd: Double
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
        // 1) Try exact-span neighbors on each of the 4 sides of `target`.
        // Prefer sides where a single neighbor shares the entire edge (direct split sibling)
        // and where merging eliminates the split boundary (fewer remaining interior dividers / cleaner grid alignment).
        var exactCandidates: [(neighborCount: Int, dividerCount: Int, zones: [LayoutZone])] = []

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
                let divCount = countDistinctInteriorBoundaries(in: candidate)
                exactCandidates.append((matchedIndices.count, divCount, candidate))
            }
        }

        if let bestExact = exactCandidates.min(by: { lhs, rhs in
            if lhs.neighborCount != rhs.neighborCount {
                return lhs.neighborCount < rhs.neighborCount
            }
            return lhs.dividerCount < rhs.dividerCount
        }) {
            return bestExact.zones
        }

        // 2) Fallback for overhanging T-junction or pinwheel layouts:
        // Expand a neighbor that spans across `target` along `side` while trimming any perpendicular neighbor overlapping the overhang.
        for side in [ZoneEdge.left, .right, .top, .bottom] {
            for idx in zones.indices {
                let n = zones[idx].rect
                var candidate = zones

                switch side {
                case .left:
                    guard abs(n.maxX - target.minX) <= 1e-4,
                          n.minY <= target.minY + 1e-4,
                          n.maxY >= target.maxY - 1e-4 else { continue }
                    candidate[idx].rect.width = target.maxX - n.minX
                    for otherIdx in candidate.indices where otherIdx != idx {
                        var b = candidate[otherIdx].rect
                        let overlapY = min(b.maxY, n.maxY) - max(b.minY, n.minY)
                        if overlapY > 1e-4, abs(b.minX - target.minX) <= 1e-4, b.maxX - target.maxX >= minimumZoneDimension {
                            let oldMaxX = b.maxX
                            b.x = target.maxX
                            b.width = oldMaxX - target.maxX
                            candidate[otherIdx].rect = b
                        }
                    }
                case .right:
                    guard abs(n.minX - target.maxX) <= 1e-4,
                          n.minY <= target.minY + 1e-4,
                          n.maxY >= target.maxY - 1e-4 else { continue }
                    let oldMaxX = n.maxX
                    candidate[idx].rect.x = target.minX
                    candidate[idx].rect.width = oldMaxX - target.minX
                    for otherIdx in candidate.indices where otherIdx != idx {
                        var b = candidate[otherIdx].rect
                        let overlapY = min(b.maxY, n.maxY) - max(b.minY, n.minY)
                        if overlapY > 1e-4, abs(b.maxX - target.maxX) <= 1e-4, target.minX - b.minX >= minimumZoneDimension {
                            b.width = target.minX - b.minX
                            candidate[otherIdx].rect = b
                        }
                    }
                case .top:
                    guard abs(n.maxY - target.minY) <= 1e-4,
                          n.minX <= target.minX + 1e-4,
                          n.maxX >= target.maxX - 1e-4 else { continue }
                    candidate[idx].rect.height = target.maxY - n.minY
                    for otherIdx in candidate.indices where otherIdx != idx {
                        var b = candidate[otherIdx].rect
                        let overlapX = min(b.maxX, n.maxX) - max(b.minX, n.minX)
                        if overlapX > 1e-4, abs(b.minY - target.minY) <= 1e-4, b.maxY - target.maxY >= minimumZoneDimension {
                            let oldMaxY = b.maxY
                            b.y = target.maxY
                            b.height = oldMaxY - target.maxY
                            candidate[otherIdx].rect = b
                        }
                    }
                case .bottom:
                    guard abs(n.minY - target.maxY) <= 1e-4,
                          n.minX <= target.minX + 1e-4,
                          n.maxX >= target.maxX - 1e-4 else { continue }
                    let oldMaxY = n.maxY
                    candidate[idx].rect.y = target.minY
                    candidate[idx].rect.height = oldMaxY - target.minY
                    for otherIdx in candidate.indices where otherIdx != idx {
                        var b = candidate[otherIdx].rect
                        let overlapX = min(b.maxX, n.maxX) - max(b.minX, n.minX)
                        if overlapX > 1e-4, abs(b.maxY - target.maxY) <= 1e-4, target.minY - b.minY >= minimumZoneDimension {
                            b.height = target.minY - b.minY
                            candidate[otherIdx].rect = b
                        }
                    }
                }

                if (try? LayoutValidator.validateZones(candidate)) != nil {
                    return candidate
                }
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

    /// Discovers all shared interior vertical and horizontal divider lines in `layout` for direct canvas drag-resizing.
    static func interiorDividers(in layout: SavedLayout) -> [CanvasDivider] {
        var dividers: [CanvasDivider] = []

        // Collect unique interior X boundaries (`0.01 .. 0.99`)
        var verticalXs: [Double] = []
        var horizontalYs: [Double] = []

        for zone in layout.zones {
            let rx = zone.rect.maxX
            if rx > 1e-3, rx < 1.0 - 1e-3, !verticalXs.contains(where: { abs($0 - rx) <= 1e-3 }) {
                verticalXs.append(rx)
            }
            let ry = zone.rect.maxY
            if ry > 1e-3, ry < 1.0 - 1e-3, !horizontalYs.contains(where: { abs($0 - ry) <= 1e-3 }) {
                horizontalYs.append(ry)
            }
        }

        for (idx, x) in verticalXs.sorted().enumerated() {
            let touching = layout.zones.filter { abs($0.rect.maxX - x) <= 1e-3 || abs($0.rect.minX - x) <= 1e-3 }
            let minY = touching.map(\.rect.minY).min() ?? 0
            let maxY = touching.map(\.rect.maxY).max() ?? 1
            dividers.append(
                CanvasDivider(
                    id: "v-\(idx)-\(Int(round(x * 1000)))",
                    isVertical: true,
                    position: x,
                    spanStart: minY,
                    spanEnd: maxY
                )
            )
        }

        for (idx, y) in horizontalYs.sorted().enumerated() {
            let touching = layout.zones.filter { abs($0.rect.maxY - y) <= 1e-3 || abs($0.rect.minY - y) <= 1e-3 }
            let minX = touching.map(\.rect.minX).min() ?? 0
            let maxX = touching.map(\.rect.maxX).max() ?? 1
            dividers.append(
                CanvasDivider(
                    id: "h-\(idx)-\(Int(round(y * 1000)))",
                    isVertical: false,
                    position: y,
                    spanStart: minX,
                    spanEnd: maxX
                )
            )
        }

        return dividers
    }

    /// Moves an interior boundary line from `currentBoundary` to `newPosition` (snapped to 1% increments),
    /// preserving a valid gapless partition and minimum zone dimensions.
    @discardableResult
    static func setInteriorBoundary(
        in layout: inout SavedLayout,
        isVertical: Bool,
        currentBoundary: Double,
        newPosition: Double
    ) -> Bool {
        let snapped = (newPosition * 100).rounded() / 100
        let clamped = min(1.0 - minimumZoneDimension, max(minimumZoneDimension, snapped))
        let delta = clamped - currentBoundary
        guard abs(delta) >= 0.005 else { return false }

        var candidate = layout.zones
        for idx in candidate.indices {
            var r = candidate[idx].rect
            if isVertical {
                if abs(r.maxX - currentBoundary) <= 1e-3 {
                    let newWidth = r.width + delta
                    guard newWidth >= minimumZoneDimension else { return false }
                    r.width = newWidth
                } else if abs(r.minX - currentBoundary) <= 1e-3 {
                    let newWidth = r.width - delta
                    guard newWidth >= minimumZoneDimension else { return false }
                    r.x += delta
                    r.width = newWidth
                }
            } else {
                if abs(r.maxY - currentBoundary) <= 1e-3 {
                    let newHeight = r.height + delta
                    guard newHeight >= minimumZoneDimension else { return false }
                    r.height = newHeight
                } else if abs(r.minY - currentBoundary) <= 1e-3 {
                    let newHeight = r.height - delta
                    guard newHeight >= minimumZoneDimension else { return false }
                    r.y += delta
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
        let orderByID = Dictionary(uniqueKeysWithValues: layout.zones.map { ($0.id, $0.order) })
        let previousAssignments = layout.assignments.sorted {
            (orderByID[$0.zoneID] ?? Int.max) < (orderByID[$1.zoneID] ?? Int.max)
        }
        layout.zones = newZones
        var preserved: [AppAssignment] = []
        for (idx, prior) in previousAssignments.enumerated() where idx < newZones.count {
            var updated = prior
            updated.zoneID = newZones[idx].id
            preserved.append(updated)
        }
        layout.assignments = preserved
    }

    // MARK: - App assignments (one app per zone; multi-zone same-app allowed when disambiguated by windowTitleHint)

    static func assignApp(
        _ app: AssignedApp,
        toZone zoneID: String,
        windowTitleHint: String? = nil,
        launchTarget: String? = nil,
        in layout: inout SavedLayout
    ) {
        guard layout.zones.contains(where: { $0.id == zoneID }) else { return }
        let normalizedBundleID = app.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedBundleID.isEmpty else { return }
        let normalizedHint = windowTitleHint?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasHint = (normalizedHint?.isEmpty == false)

        // Clear any previous app in `zoneID`, and clear other zones holding this app unless both have distinct non-empty windowTitleHints.
        layout.assignments.removeAll { existing in
            if existing.zoneID == zoneID {
                return true
            }
            guard existing.app.bundleIdentifier.lowercased() == normalizedBundleID else {
                return false
            }
            guard hasHint,
                  let existingHint = existing.windowTitleHint?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !existingHint.isEmpty,
                  existingHint.caseInsensitiveCompare(normalizedHint ?? "") != .orderedSame else {
                return true
            }
            return false
        }
        layout.assignments.append(
            AppAssignment(
                zoneID: zoneID,
                app: app,
                windowTitleHint: normalizedHint,
                launchTarget: launchTarget
            )
        )
    }

    static func setWindowTitleHint(
        _ hint: String?,
        forZone zoneID: String,
        in layout: inout SavedLayout
    ) {
        guard let idx = layout.assignments.firstIndex(where: { $0.zoneID == zoneID }) else { return }
        let trimmed = hint?.trimmingCharacters(in: .whitespacesAndNewlines)
        layout.assignments[idx].windowTitleHint = (trimmed?.isEmpty == false) ? trimmed : nil
    }

    static func setLaunchTarget(
        _ target: String?,
        forZone zoneID: String,
        in layout: inout SavedLayout
    ) {
        guard let idx = layout.assignments.firstIndex(where: { $0.zoneID == zoneID }) else { return }
        let trimmed = target?.trimmingCharacters(in: .whitespacesAndNewlines)
        layout.assignments[idx].launchTarget = (trimmed?.isEmpty == false) ? trimmed : nil
    }

    static func clearAssignment(inZone zoneID: String, in layout: inout SavedLayout) {
        layout.assignments.removeAll { $0.zoneID == zoneID }
    }

    static func unassignApp(bundleIdentifier: String, in layout: inout SavedLayout) {
        let key = bundleIdentifier.lowercased()
        layout.assignments.removeAll { $0.app.bundleIdentifier.lowercased() == key }
    }

    static func assignment(forZone zoneID: String, in layout: SavedLayout) -> AppAssignment? {
        layout.assignments.first(where: { $0.zoneID == zoneID })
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

    /// Swaps the app assignments of `firstZoneID` and `secondZoneID` (preserving `windowTitleHint` and any per-zone metadata).
    static func swapAssignments(
        firstZoneID: String,
        secondZoneID: String,
        in layout: inout SavedLayout
    ) {
        guard firstZoneID != secondZoneID,
              layout.zones.contains(where: { $0.id == firstZoneID }),
              layout.zones.contains(where: { $0.id == secondZoneID }) else {
            return
        }
        let firstAssignment = assignment(forZone: firstZoneID, in: layout)
        let secondAssignment = assignment(forZone: secondZoneID, in: layout)

        layout.assignments.removeAll { $0.zoneID == firstZoneID || $0.zoneID == secondZoneID }
        if var first = firstAssignment {
            first.zoneID = secondZoneID
            layout.assignments.append(first)
        }
        if var second = secondAssignment {
            second.zoneID = firstZoneID
            layout.assignments.append(second)
        }
    }

    /// Rotates assigned apps one step forward through non-blocked zones (ordered by `order`), cycling the last zone's app to the first zone.
    @discardableResult
    static func rotateAssignmentsClockwise(in layout: inout SavedLayout) -> Bool {
        let eligibleZones = layout.zones
            .filter { !$0.isScreenBlocked }
            .sorted { $0.order < $1.order }
        guard eligibleZones.count >= 2, !layout.assignments.isEmpty else {
            return false
        }

        let currentAssignments: [AppAssignment?] = eligibleZones.map { assignment(forZone: $0.id, in: layout) }
        guard currentAssignments.contains(where: { $0 != nil }) else {
            return false
        }

        let eligibleIDs = Set(eligibleZones.map(\.id))
        layout.assignments.removeAll { eligibleIDs.contains($0.zoneID) }

        for (idx, zone) in eligibleZones.enumerated() {
            let sourceIdx = (idx - 1 + eligibleZones.count) % eligibleZones.count
            if var moved = currentAssignments[sourceIdx] {
                moved.zoneID = zone.id
                layout.assignments.append(moved)
            }
        }
        return true
    }

    /// The zone under a point in the editor canvas. Shared edges belong to the zone that starts there, and the outer canvas edge still belongs to the zone that touches it.
    static func zoneID(atCanvasPoint point: CGPoint, canvasSize: CGSize, in zones: [LayoutZone]) -> String? {
        guard canvasSize.width > 0, canvasSize.height > 0 else { return nil }
        return zoneID(
            atNormalizedX: Double(point.x / canvasSize.width),
            y: Double(point.y / canvasSize.height),
            in: zones
        )
    }

    static func zoneID(atNormalizedX x: Double, y: Double, in zones: [LayoutZone]) -> String? {
        let hits = zones.filter { containsDropPoint(x: x, y: y, rect: $0.rect) }
        return hits.min(by: { $0.rect.area < $1.rect.area })?.id
    }

    static func containsDropPoint(x: Double, y: Double, rect: NormalizedRect) -> Bool {
        containsDropCoordinate(x, min: rect.x, max: rect.maxX) &&
            containsDropCoordinate(y, min: rect.y, max: rect.maxY)
    }

    private static func containsDropCoordinate(_ value: Double, min: Double, max: Double) -> Bool {
        guard value >= min else { return false }
        if value < max { return true }
        return abs(max - 1) < 1e-6 && value <= 1 + 1e-6
    }

    // MARK: - Private helpers

    private static func countDistinctInteriorBoundaries(in zones: [LayoutZone]) -> Int {
        var verticalXs: [Double] = []
        var horizontalYs: [Double] = []
        for zone in zones {
            let rx = zone.rect.maxX
            if rx > 1e-3, rx < 1.0 - 1e-3, !verticalXs.contains(where: { abs($0 - rx) <= 1e-3 }) {
                verticalXs.append(rx)
            }
            let ry = zone.rect.maxY
            if ry > 1e-3, ry < 1.0 - 1e-3, !horizontalYs.contains(where: { abs($0 - ry) <= 1e-3 }) {
                horizontalYs.append(ry)
            }
        }
        return verticalXs.count + horizontalYs.count
    }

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
